# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # A connected shop's TikTok listing (capability tiktok-shop-channel): the
    # map of its SKUs kept in Inclamo::TiktokShopProduct, what the team's
    # product picker and the AI agent may send as a product card.
    #
    # - Only products live on TikTok (status ACTIVATE) are offered. Before a
    #   card is sent the product is read from TikTok again (Get Product), so
    #   a product taken down since the last sync is refused.
    # - Every title, price and stock comes from TikTok's Get Product: price is
    #   the SKU's `sale_price`, "the local display price shown on the product
    #   page before any discounts", stock the sum of its warehouses' quantity.
    # - A store's own product is found by TikTok's external SKU id first
    #   (the id TikTok's store connectors keep, for Shopify the variant id),
    #   then by the seller SKU, then by the barcode; the title last.
    #
    # The map is filled by CatalogSyncJob (sync!) once a day and when a shop
    # is searched before it was ever synced.
    class Products
      LIMIT = 10
      PAGE_SIZE = 100
      # Get Product is called once per product: a pause between calls keeps
      # the sync near TikTok's suggested pace for read calls (Rate limits,
      # "Standard read or sync APIs: 3-10 requests/second").
      PACE = 0.25
      THROTTLE_WAIT = 5
      MAX_PAGES = 200
      SYNC_HOLD = 15.minutes

      def initialize(connection, client: nil, pause: ->(seconds) { sleep(seconds) })
        @connection = connection
        @client = client
        @pause = pause
      end

      # The live SKUs whose title holds every word of `query`, or whose ids
      # are `query`, at most LIMIT: an external SKU id first, then a seller
      # SKU, then a barcode, then TikTok's own ids, then titles. Without a
      # query, the first live SKUs by title.
      def search(query)
        sync_soon if @connection.products.none?
        text = query.to_s.strip.first(200)
        live = @connection.products.live
        return live.order(:title, :id).limit(LIMIT).to_a if text.blank?

        found = []
        exact_scopes(live, text).each do |scope|
          found |= scope.order(:id).limit(LIMIT).to_a
          return found.first(LIMIT) if found.size >= LIMIT
        end
        (found | title_scope(live, text).order(:title, :id).limit(LIMIT).to_a).first(LIMIT)
      end

      # The product as TikTok lists it now, its SKUs written to the map, when
      # it is live; nil when it is not, or TikTok does not know it. TikTok
      # refusing to answer or failing is raised: it says nothing of the product.
      def live_product(product_id)
        return unless Mapping.number?(product_id)

        detail = client.product(product_id.to_s)
        store!(detail, at: Time.current) if detail['id'].to_s == product_id.to_s
        return unless detail['id'].to_s == product_id.to_s && detail['status'] == LIVE_PRODUCT_STATUS

        @connection.products.live.where(product_id: product_id.to_s).order(:id).first
      rescue Error::NotFound => e
        Rails.logger.info("[inclamo] TikTok Shop product #{product_id} not read for connection #{@connection.id}: #{e.class.name} #{e.code}")
        nil
      end

      # Reads the shop's live listing into the map: Search Products for the
      # live products, Get Product for each. A product TikTok did not answer
      # for keeps what the map knew; SKUs no longer live are removed only once
      # the whole listing was read. Returns the number of SKUs written.
      def sync!
        started = Time.current
        written = 0
        token = nil
        MAX_PAGES.times do
          data = with_throttle_wait { client.search_products(page_size: PAGE_SIZE, page_token: token, status: LIVE_PRODUCT_STATUS) }
          Array(data['products']).each { |summary| written += sync_product(summary, started) }
          token = data['next_page_token'].presence
          next if token

          @connection.products.where('synced_at IS NULL OR synced_at < ?', started).delete_all
          return written
        end
        Rails.logger.warn("[inclamo] TikTok Shop catalog of connection #{@connection.id} has more than #{MAX_PAGES} pages; nothing removed")
        written
      end

      # The answer's shape (docs/ai-connector.md §5.5, Product).
      def self.present(row)
        {
          product_id: row.product_id, sku_id: row.sku_id, title: row.title.to_s,
          price: { amount: row.price_amount, currency: row.price_currency },
          stock: row.stock, status: row.status
        }
      end

      private

      def client
        @client ||= Client.for_connection(@connection)
      end

      # A shop searched before its first sync is synced in the background,
      # once in SYNC_HOLD.
      def sync_soon
        return unless Rails.cache.write("inclamo:tiktok_shop:catalog_sync:#{@connection.id}", true, expires_in: SYNC_HOLD, unless_exist: true)

        Inclamo::TiktokShop::CatalogSyncJob.perform_later(@connection.id)
      end

      def exact_scopes(live, text)
        ids = [text, text[%r{\Agid://shopify/ProductVariant/(\d+)\z}, 1]].compact.uniq
        [live.where(external_sku_id: ids), live.where('LOWER(seller_sku) = ?', text.downcase),
         live.where(barcode: text), live.where(sku_id: text).or(live.where(product_id: text))]
      end

      def title_scope(live, text)
        text.split(/\s+/).first(5).reduce(live) do |scope, word|
          scope.where('title ILIKE ?', "%#{ActiveRecord::Base.sanitize_sql_like(word)}%")
        end
      end

      def sync_product(summary, started)
        id = summary.is_a?(Hash) ? summary['id'].to_s : ''
        return 0 unless Mapping.valid_id?(id)

        @pause.call(PACE)
        detail = with_throttle_wait { client.product(id) }
        detail['id'].to_s == id ? store!(detail, at: started) : 0
      rescue Error::NotFound
        0
      rescue Error::Unauthorized, Error::Throttled
        # The token is refused, or TikTok still throttles after a wait: the
        # run stops and nothing is removed.
        raise
      rescue Error => e
        # TikTok did not answer for this product: what the map knew of it stays.
        Rails.logger.info("[inclamo] TikTok Shop product #{id} kept from the last sync of connection #{@connection.id}: #{e.class.name}")
        @connection.products.where(product_id: id).update_all(synced_at: started)
        0
      end

      def with_throttle_wait
        yield
      rescue Error::QuotaExceeded
        raise
      rescue Error::Throttled
        @pause.call(THROTTLE_WAIT)
        yield
      end

      # Writes the SKUs of a Get Product answer; SKUs the product no longer
      # has are removed. Returns the number of SKUs written.
      def store!(detail, at:)
        product_id = detail['id'].to_s
        skus = Array(detail['skus']).select { |sku| sku.is_a?(Hash) && Mapping.valid_id?(sku['id']) }
        Inclamo::TiktokShopProduct.transaction do
          skus.each { |sku| write_sku(product_id, detail, sku, at) }
          @connection.products.where(product_id: product_id).where.not(sku_id: skus.map { |sku| sku['id'].to_s }).delete_all
        end
        skus.size
      end

      def write_sku(product_id, detail, sku, at)
        row = @connection.products.find_or_initialize_by(sku_id: sku['id'].to_s)
        price = sku['price'].is_a?(Hash) ? sku['price'] : {}
        row.update!(
          product_id: product_id, external_sku_id: text(sku['external_sku_id']), seller_sku: text(sku['seller_sku']),
          barcode: text(sku.dig('identifier_code', 'code')), title: sku_title(detail, sku),
          price_amount: text(price['sale_price']), price_currency: text(price['currency']), stock: stock(sku),
          status: sku_status(detail, sku), synced_at: at
        )
      end

      # The product's title, with the SKU's sales attributes when the
      # product has several SKUs ("Desk lamp (Black)").
      def sku_title(detail, sku)
        title = detail['title'].to_s.strip
        values = Array(sku['sales_attributes']).filter_map { |one| one.is_a?(Hash) ? one['value_name'].to_s.strip.presence : nil }
        named = Array(detail['skus']).size > 1 && values.any? ? "#{title} (#{values.join(', ')})" : title
        named.first(255)
      end

      # The product's status; a SKU TikTok deactivated is not live whatever
      # its product is.
      def sku_status(detail, sku)
        return 'DEACTIVATED' if sku.dig('status_info', 'status') == 'DEACTIVATED'

        text(detail['status'])
      end

      def stock(sku)
        quantities = Array(sku['inventory']).filter_map { |one| one['quantity'] if one.is_a?(Hash) && one['quantity'].is_a?(Integer) }
        quantities.empty? ? nil : quantities.sum
      end

      def text(value)
        value.to_s.strip.first(255).presence
      end
    end
  end
end
