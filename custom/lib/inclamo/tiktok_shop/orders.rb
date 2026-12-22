# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # The TikTok Shop orders of one conversation's buyer (capability
    # tiktok-shop-channel, docs/ai-connector.md §5.5), read from TikTok Shop's
    # Order API for the side panel and the AI agent. Only the orders whose
    # buyer is the conversation's buyer (TikTok's `user_id`, the id the
    # conversation's contact was made for, Mapping.buyer_user_id) are ever
    # answered; another buyer's order is answered exactly as an order that
    # does not exist. TikTok refusing to answer (a permission the app was not
    # given, for one) or failing is neither: it is raised, and nobody is told
    # that there is no such order. Nothing here changes an order.
    #
    # An order is presented with the field names of the contract (`Order`):
    # TikTok's own status words, its times as ISO-8601, its total, its items
    # (TikTok gives one line item per unit, so units of a SKU are counted),
    # its packages and its cancellation, return and refund requests
    # (AfterSales). When those could not be read the order is still answered,
    # with `after_sales` null, and the failure is logged without buyer data.
    class Orders
      LIMIT = 10

      def initialize(connection:, conversation:, client: nil)
        @connection = connection
        @conversation = conversation
        @client = client
      end

      # TikTok's buyer user id of the conversation, or nil when it has none.
      def buyer_user_id
        @buyer_user_id ||= Mapping.buyer_user_id(@conversation)
      end

      # The buyer's orders of this shop, newest first, at most LIMIT.
      def list
        return [] unless buyer_user_id

        data = client.order_list(buyer_user_id: buyer_user_id, page_size: LIMIT, sort_field: 'create_time', sort_order: 'DESC')
        with_after_sales(Array(data['orders']).select { |order| buyers?(order) }.first(LIMIT).map { |order| self.class.present(order) })
      end

      # One of the buyer's orders with its tracking events, or nil for an
      # order that does not exist or is not the buyer's.
      def find(order_id)
        order = owned(order_id)
        return unless order

        with_after_sales([self.class.present(order)]).sole.merge(tracking: tracking(order['id'].to_s))
      end

      # TikTok's order when it is one of the buyer's, else nil: no order has
      # this id, it is not the seller's, or it is another buyer's. Any other
      # refusal, and a failure of TikTok itself, is raised.
      def owned(order_id)
        return unless buyer_user_id && Mapping.number?(order_id)

        data = client.order_detail([order_id.to_s])
        order = Array(data['orders']).find { |one| one.is_a?(Hash) && one['id'].to_s == order_id.to_s }
        order if order && buyers?(order)
      rescue Error::NotFound => e
        Rails.logger.info("[inclamo] TikTok Shop order not read for conversation #{@conversation.id}: #{e.class.name} #{e.code}")
        nil
      end

      # The carrier's events of an order, newest first. An order TikTok has
      # no tracking for yet answers none; TikTok names no code for that, so a
      # refusal answers none as well, and the log says it was one.
      def tracking(order_id)
        data = client.order_tracking(order_id)
        Array(data['tracking']).filter_map { |event| self.class.event(event) }.sort_by { |event| event[:time].to_s }.reverse
      rescue Error::NotFound, Error::Refused => e
        Rails.logger.info("[inclamo] TikTok Shop tracking not read for conversation #{@conversation.id}: #{e.class.name} #{e.code}")
        []
      end

      class << self
        def present(order)
          payment = order['payment'].is_a?(Hash) ? order['payment'] : {}
          {
            id: order['id'].to_s,
            status: order['status'].presence,
            created_at: time(order['create_time']),
            updated_at: time(order['update_time']),
            total: { amount: payment['total_amount'].presence, currency: payment['currency'].presence },
            items: items(order),
            packages: packages(order),
            after_sales: nil
          }
        end

        def event(event)
          return unless event.is_a?(Hash)

          millis = event['update_time_millis'].to_i
          { time: millis.positive? ? Time.zone.at(millis / 1000.0).utc.iso8601 : nil, description: event['description'].to_s.strip }
        end

        private

        def line_items(order)
          Array(order['line_items']).select { |item| item.is_a?(Hash) }
        end

        # TikTok has one line item per unit: the units of a SKU are one item here.
        def items(order)
          line_items(order).group_by { |item| [item['product_id'].to_s, item['sku_id'].to_s] }.map do |(product_id, sku_id), units|
            first = units.first
            { product_id: product_id, sku_id: sku_id, title: item_title(first), quantity: units.size }
          end
        end

        def item_title(item)
          name = item['product_name'].to_s.strip
          variant = item['sku_name'].to_s.strip
          variant.present? && variant != name ? "#{name} (#{variant})" : name
        end

        # A package's status, carrier and tracking number are those of its
        # line items; an order of one package may name them on the order.
        def packages(order)
          list = Array(order['packages']).select { |package| package.is_a?(Hash) && package['id'].present? }
          single = list.size == 1
          list.map do |package|
            item = line_items(order).find { |one| one['package_id'].to_s == package['id'].to_s }
            {
              id: package['id'].to_s,
              status: item&.dig('package_status').presence,
              carrier: item&.dig('shipping_provider_name').presence || (single ? order['shipping_provider'].presence : nil),
              tracking_number: item&.dig('tracking_number').presence || (single ? order['tracking_number'].presence : nil)
            }
          end
        end

        def time(seconds)
          value = seconds.to_i
          value.positive? ? Time.zone.at(value).utc.iso8601 : nil
        end
      end

      private

      def client
        @client ||= Client.for_connection(@connection)
      end

      def buyers?(order)
        order.is_a?(Hash) && buyer_user_id.present? && order['user_id'].to_s == buyer_user_id
      end

      # The orders with their after-sales requests, or with `after_sales` nil
      # when TikTok did not answer for them.
      def with_after_sales(presented)
        return presented if presented.empty?

        found = AfterSales.new(client).by_order(presented.pluck(:id))
        presented.map { |order| order.merge(after_sales: found.fetch(order[:id], [])) }
      rescue Error => e
        Rails.logger.warn("[inclamo] TikTok Shop after-sales not read for conversation #{@conversation.id}: #{e.class.name} #{e.code}")
        presented
      end
    end
  end
end
