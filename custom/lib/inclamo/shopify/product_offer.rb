# frozen_string_literal: true

module Inclamo
  module Shopify
    # What may be said in public of one product as the store has it now: the
    # price, whether it can be bought and in which options. Nil for a product
    # that is not offered, and while the store does not say. Remembered for a
    # minute.
    class ProductOffer
      KEPT_FOR = 60 # seconds
      TIME_LIMIT = 3 # seconds
      DEFAULT_OPTION = [ProductSearch::DEFAULT_VARIANT].freeze

      def self.of(account_id, product_gid)
        new(Catalogue.new(account_id), product_gid).fetch
      end

      def initialize(catalogue, product_gid)
        @catalogue = catalogue
        @product_gid = product_gid
      end

      # { title:, url:, price:, currency:, available:, options: [{ name:, values: }],
      #   variants: [[values, whether it can be bought], ...] }
      # `options` have what can be bought alone. `variants` is nil when the store
      # has more than were read.
      def fetch
        return if @catalogue.error

        kept = ::Redis::Alfred.get(memory_key)
        return JSON.parse(kept, symbolize_names: true) if kept

        ask.tap { |offer| ::Redis::Alfred.setex(memory_key, offer.to_json, KEPT_FOR) if offer }
      rescue Error => e
        Rails.logger.warn("Inclamo: the store did not say what #{@product_gid} costs. #{e.class}")
        nil
      end

      private

      def ask
        node = StoreConnection.new(@catalogue.connection, time_limit: TIME_LIMIT).query(:product_offer, { id: @product_gid })['product']
        return unless node && node['status'] == 'ACTIVE' && !node['isGiftCard']

        for_sale = node.dig('variants', 'nodes').select { |variant| variant['availableForSale'] }
        { title: node['title'], url: node['onlineStoreUrl'], **price(node['priceRangeV2']), available: for_sale.any?,
          options: options(node, for_sale), variants: (variants(node) unless more?(node)) }
      end

      # One price that is true of whatever is chosen, or none: "it costs 99"
      # would be wrong for the sizes that cost more.
      def price(range)
        least, most = range.values_at('minVariantPrice', 'maxVariantPrice')
        { price: (format('%.2f', least['amount'].to_d) if least['amount'].to_d == most['amount'].to_d), currency: least['currencyCode'] }
      end

      # With the values that can be bought in some variant. When the store has
      # more variants than were read, all of them are named.
      def options(node, for_sale)
        offered = for_sale.flat_map { |variant| variant['selectedOptions'].map { |one| one.values_at('name', 'value') } }.to_set
        node['options'].reject { |option| option['values'] == DEFAULT_OPTION }.map do |option|
          { name: option['name'], values: option['values'].select { |value| more?(node) || offered.include?([option['name'], value]) } }
        end
      end

      def variants(node)
        node.dig('variants', 'nodes').map { |variant| [variant['selectedOptions'].pluck('value'), variant['availableForSale']] }
      end

      def more?(node)
        node.dig('variants', 'pageInfo', 'hasNextPage')
      end

      def memory_key
        connection = @catalogue.connection
        "inclamo:shopify:#{connection.account_id}:offer:#{connection.shop_domain}:#{@product_gid}"
      end
    end
  end
end
