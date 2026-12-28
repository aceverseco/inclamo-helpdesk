# frozen_string_literal: true

module Inclamo
  module Provisioning
    # Reads a store's primary domain from Shopify, through the connection its
    # account has, and names it as the address of the store's storefront inbox
    # (StorefrontAddress). Run once a day for every store
    # (Inclamo::StorefrontAddressJob) and at once by the operator
    # (rake inclamo:provisioning:storefront_address).
    #
    # A store that cannot be read keeps its address, and the result says why:
    # the account is not active, has no storefront inbox or no store
    # connection; the connection leads to another store; Shopify names no
    # domain that reads as an address; or the store or the store app refused
    # or did not answer (the name of the Shopify::Error).
    class StorefrontReading
      # Seconds the store has to answer, a new key from the store app included.
      TIME_LIMIT = 10

      # The store was read, and what it said is not taken; the message is the reason.
      class NotTaken < StandardError; end

      def initialize(row)
        @row = row
      end

      # The store is asked before its row is locked, so the row may have
      # changed meanwhile: a store that was suspended or erased since gets no
      # address.
      def call
        return unread('account_not_active') unless active?
        return unread('no_storefront_chat') unless @row.storefront_inbox_id

        address = primary_address
        result = @row.with_lock { active? ? StorefrontAddress.name!(@row, address) : unread('account_not_active') }
        StorefrontAddress.announce(result)
        result
      rescue Shopify::Error => e
        unread(e.class.name.demodulize.underscore)
      rescue NotTaken => e
        unread(e.message)
      end

      private

      def active?
        @row.active? && @row.account.present? && @row.account.active?
      end

      def primary_address
        connection = ShopifyConnection.find_by(account_id: @row.account_id)
        raise NotTaken, 'not_connected' unless connection

        shop = Shopify::StoreConnection.new(connection, time_limit: TIME_LIMIT).query(:shop_domain)['shop'] || {}
        raise NotTaken, 'other_store' unless shop['myshopifyDomain'].to_s.downcase == @row.shop_domain

        StorefrontAddress.origin("https://#{shop.dig('primaryDomain', 'host')}") || raise(NotTaken, 'no_domain')
      end

      def unread(reason)
        StorefrontAddress::Result.new(outcome: 'unread', reason: reason)
      end
    end
  end
end
