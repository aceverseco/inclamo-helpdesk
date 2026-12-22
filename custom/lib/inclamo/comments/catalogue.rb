# frozen_string_literal: true

module Inclamo
  module Comments
    # The store's catalogue for the Comments section (capability
    # social-comments): the search of every product dialog (Shopify::ProductSearch)
    # without a conversation, and one product as it is on sale now. What cannot be
    # answered is raised as NotAllowed, with words for the person who asked.
    class Catalogue
      PRODUCT_ID = %r{\Agid://shopify/Product/\d{1,20}\z}
      # An unlisted product is for sale to whoever has its address.
      FOR_SALE = %w[ACTIVE UNLISTED].freeze

      def initialize(account)
        @account = account
      end

      # As Shopify::ProductSearch#call answers.
      def search(text, after: nil)
        from_store { Shopify::ProductSearch.new(connection).call(text, after: after) }
      end

      # The product as Shopify::ProductSearch presents one, with
      # `more_variants` when it has more than were read. Asked anew each time.
      def product(id)
        raise NotAllowed, :product_not_found unless id.to_s.match?(PRODUCT_ID)

        node = from_store { Shopify::StoreConnection.new(connection).query(:product_by_id, { id: id })['product'] }
        raise NotAllowed, :product_not_found unless node && FOR_SALE.include?(node['status'])

        Shopify::ProductSearch.present_product(node, currency: connection.shop_currency)
                              .merge(more_variants: node.dig('variants', 'pageInfo', 'hasNextPage') == true)
      end

      private

      def connection
        @connection ||= Inclamo::ShopifyConnection.find_by(account_id: @account.id).tap do |record|
          raise NotAllowed.new(:not_connected, http_status: :conflict) unless record
          raise NotAllowed.new(:connection_broken, http_status: :conflict) if record.broken?
          raise NotAllowed, :missing_scope if (Shopify::ProductSearch::SCOPES - record.scopes).any?
        end
      end

      def from_store
        yield
      rescue Shopify::Error::ConnectionBroken, Shopify::Error::Unauthorized
        raise NotAllowed.new(:connection_broken, http_status: :conflict)
      rescue Shopify::Error => e
        raise NotAllowed, :missing_scope if e.is_a?(Shopify::Error::QueryError) && e.access_denied?

        raise NotAllowed.new(:store_unavailable, http_status: :bad_gateway)
      end
    end
  end
end
