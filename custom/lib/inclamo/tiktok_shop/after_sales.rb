# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # The cancellation, return and refund requests of some of a buyer's
    # orders (capability tiktok-shop-channel, docs/ai-connector.md §5.5),
    # read from TikTok Shop's Return and Refund API (scope Return & Refund
    # Basic): Search Cancellations (202602) and Search Returns (202610), each
    # asked once for all the orders by `order_ids`, 50 a page.
    #
    # A request is presented in TikTok's own words: `id` is its `cancel_id`
    # or `return_id`; `type` its `cancel_type` (BUYER_CANCEL, CANCEL) or
    # `return_type` (REFUND, RETURN_AND_REFUND, REPLACEMENT, EXCHANGE);
    # `status` its `cancel_status` or `return_status`. A return TikTok says
    # was edited into another (`next_return_id`) or split into others
    # (`child_return_ids`) is left out: the newer returns carry its items.
    class AfterSales
      PAGE_SIZE = 50
      # Pages read of each search: 200 requests for at most 10 orders.
      PAGES = 4

      def initialize(client)
        @client = client
      end

      # { order id => [request, ...] } for the orders named, newest first.
      # An order without a request has no key. Raises TikTok's failure.
      def by_order(order_ids)
        ids = Array(order_ids).map(&:to_s).uniq
        return {} if ids.empty?

        requests = cancellations(ids) + returns(ids)
        requests.select { |request| ids.include?(request[:order_id]) }
                .sort_by { |request| -request[:created] }
                .group_by { |request| request[:order_id] }
                .transform_values { |list| list.map { |request| request.slice(:id, :type, :status) } }
      end

      private

      def cancellations(ids)
        pages { |token| @client.search_cancellations(order_ids: ids, page_size: PAGE_SIZE, page_token: token) }
          .flat_map { |data| Array(data['cancellations']) }
          .filter_map { |one| entry(one, 'cancel_id', 'cancel_type', 'cancel_status') }
      end

      def returns(ids)
        pages { |token| @client.search_returns(order_ids: ids, page_size: PAGE_SIZE, page_token: token) }
          .flat_map { |data| Array(data['return_orders']) }
          .reject { |one| one.is_a?(Hash) && (one['next_return_id'].present? || one['child_return_ids'].present?) }
          .filter_map { |one| entry(one, 'return_id', 'return_type', 'return_status') }
      end

      def entry(one, id, type, status)
        return unless one.is_a?(Hash) && one[type].present? && one[status].present?

        { order_id: one['order_id'].to_s, created: one['create_time'].to_i,
          id: one[id].to_s.presence, type: one[type].to_s, status: one[status].to_s }
      end

      # The answers of a search, page after page while TikTok names a next one.
      def pages
        answers = []
        token = nil
        PAGES.times do
          data = yield(token)
          answers << data
          token = data['next_page_token'].presence
          break unless token
        end
        Rails.logger.warn('[inclamo] TikTok Shop after-sales: more requests than read') if token
        answers
      end
    end
  end
end
