# frozen_string_literal: true

module Inclamo
  module Shopify
    # Products chosen earlier, by their ids, as the store has them now: the
    # title, the picture, the storefront link and the `state`:
    #   active    can be offered to a buyer;
    #   inactive  the store has it, but it is a draft, archived or a gift card;
    #   missing   the connected store does not know it (another store's too);
    #   unknown   the store could not be asked.
    # Answers are remembered for a minute and never written to the database.
    class ProductFacts
      KEPT_FOR = 60 # seconds
      # The store takes at most this many ids in one request.
      BATCH = 250
      # A list is shown without its products rather than late.
      TIME_LIMIT = 3 # seconds

      # `fresh` asks the store even for what is remembered.
      def initialize(catalogue, fresh: false)
        @catalogue = catalogue
        @fresh = fresh
        @known = {}
      end

      # { id => facts } of all the ids; those the store was not asked for are `unknown`.
      def fetch(ids)
        ids = ids.uniq
        learn(ids - @known.keys) if @catalogue.error.nil?
        ids.index_with { |id| @known[id] || facts(id, state: 'unknown') }
      end

      # One product, asked of the store itself. Raises Shopify::Error when the
      # store does not answer.
      def ask(id)
        ask_all([id], StoreConnection.new(@catalogue.connection)).fetch(id)
      end

      private

      def learn(ids)
        return if ids.empty? || @unreachable

        store = StoreConnection.new(@catalogue.connection, time_limit: TIME_LIMIT)
        # As OrderReader: through the store app, what is remembered is shown
        # only while the store itself may be read.
        store.access_token if store.record.app_key?
        @known.merge!(remembered(ids)) unless @fresh
        (ids - @known.keys).each_slice(BATCH) { |batch| ask_all(batch, store) }
      rescue Error
        @unreachable = true
      end

      def ask_all(ids, store)
        nodes = Array(store.query(:products_by_ids, { ids: ids })['nodes']).compact.index_by { |node| node['id'] }
        found = ids.index_with { |id| present(id, nodes[id]) }
        ::Redis::Alfred.pipelined { |redis| found.each { |id, product| redis.setex(memory_key(id), KEPT_FOR, product.to_json) } }
        @known.merge!(found)
        found
      end

      def remembered(ids)
        kept = ::Redis::Alfred.with { |redis| redis.mget(ids.map { |id| memory_key(id) }) }
        ids.zip(kept).filter_map { |id, text| [id, JSON.parse(text).symbolize_keys] if text }.to_h
      end

      def memory_key(id)
        connection = @catalogue.connection
        "inclamo:shopify:#{connection.account_id}:product:#{connection.shop_domain}:#{id}"
      end

      def present(id, node)
        return facts(id, state: 'missing') unless node

        offered = node['status'] == 'ACTIVE' && !node['isGiftCard']
        facts(id, **ProductSearch.present_product(node, currency: nil), state: offered ? 'active' : 'inactive')
      end

      def facts(id, state:, title: nil, image_url: nil, online_store_url: nil, **)
        { id: id, title: title, image_url: image_url, online_store_url: online_store_url, state: state }
      end
    end
  end
end
