# frozen_string_literal: true

module Inclamo
  module Shopify
    # Whether the products of an account's store can be read, as far as the
    # database knows: the store is not asked.
    class Catalogue
      attr_reader :connection

      def initialize(account_id)
        @connection = ShopifyConnection.find_by(account_id: account_id)
      end

      # Why the products cannot be read, or nil.
      def error
        return 'not_connected' unless connection
        return 'connection_broken' if connection.broken?

        'missing_scope' if missing_scopes.any?
      end

      # What a working connection lacks; until it works, that is not the question.
      def missing_scopes
        connection&.working? ? ProductSearch.new(connection).missing_scopes : []
      end

      def report
        { available: error.nil?, error: error, missing_scopes: missing_scopes }
      end
    end
  end
end
