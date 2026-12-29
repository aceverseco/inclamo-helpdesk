# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The website address of a store's storefront inbox (capability
    # app-storefront-chat). It follows the store until the team sets its own.
    #
    # The address is the store's when it is the store's Shopify address, which
    # the inbox is created with, or the one last named for the store, which is
    # kept on the store's row (`storefront_url`). Any other text is the team's
    # and is never replaced. The store app names an address with its request
    # (StorefrontChat), and Shopify itself once a day (StorefrontReading).
    class StorefrontAddress
      MAX_NAMED = 2048
      # The longest text a column of Chatwoot's models takes (ApplicationRecord).
      MAX_ORIGIN = 255

      # What came of naming an address: `changed`, `right` (the inbox carried it
      # already), `kept` (the team's, which `carried` is) or `no_inbox`; and
      # `unread`, with the reason, when no address could be read to name
      # (StorefrontReading). `carried` is what the inbox had, `named` the
      # address named.
      Result = Struct.new(:outcome, :inbox, :carried, :named, :reason, keyword_init: true) do
        def changed?
          outcome == 'changed'
        end
      end

      class << self
        # The origin of an address as it is given: the scheme, the host and a
        # port that is not the usual one. A path, a query and a name with a
        # password are dropped. Nil for anything but an absolute HTTPS address.
        def origin(value)
          return unless value.is_a?(String) && value.length <= MAX_NAMED

          uri = URI.parse(value.strip)
          return unless uri.is_a?(URI::HTTPS) && uri.host.present?

          port = ":#{uri.port}" unless uri.port == uri.default_port
          address = "https://#{uri.host.downcase}#{port}"
          address if address.length <= MAX_ORIGIN
        rescue URI::InvalidURIError
          nil
        end

        # The store's own Shopify address.
        def shopify(shop_domain)
          "https://#{shop_domain}"
        end

        # Names `address` (an origin) for the store of `row`, whose lock the
        # caller holds, and gives it to the inbox when the inbox carries the
        # store's. Nothing else of the inbox changes. The caller calls
        # `announce` with the result once the change is committed.
        def name!(row, address)
          stores = [shopify(row.shop_domain), row.storefront_url]
          row.update!(storefront_url: address)
          inbox = row.storefront_inbox
          return Result.new(outcome: 'no_inbox', named: address) unless inbox

          carried = inbox.channel.website_url
          outcome = if carried == address
                      'right'
                    elsif stores.include?(carried) && replace(inbox.channel, carried, address)
                      'changed'
                    else
                      'kept'
                    end
          carried = inbox.channel.reload.website_url if outcome == 'kept'
          Result.new(outcome: outcome, inbox: inbox, carried: carried, named: address)
        end

        # The dashboard keeps the inbox list in the browser until the account's
        # cache key changes, which only a change of the inbox's row does, not of
        # its channel. Without this an open settings page would send the old
        # address back with its next save.
        def announce(result)
          result.inbox.update_account_cache if result&.changed?
        end

        # The host of the store's Shopify address, for a storefront inbox that
        # carries the address last named for the store; nil for any other inbox.
        def shopify_host(inbox)
          row = inbox && ProvisionedAccount.find_by(storefront_inbox_id: inbox.id)
          row.shop_domain if row&.storefront_url.present? && inbox.channel.website_url == row.storefront_url
        end

        private

        # Whether the address was replaced: not when somebody saved another one
        # since it was read.
        def replace(channel, carried, address)
          Channel::WebWidget.where(id: channel.id, website_url: carried)
                            .update_all(website_url: address, updated_at: Time.current) == 1 # rubocop:disable Rails/SkipsModelValidations
        end
      end
    end
  end
end
