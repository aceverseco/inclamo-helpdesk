# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Connects a shop on a marketplace with a key an administrator entered
    # (capability marketplace-connection): the platform is asked first, and only
    # a key it took makes a connection, with the lists to read and an API inbox
    # named "<platform> · <shop name>". They are made together or not at all.
    # `save` alone is for an account that signed in at its platform (SignIn),
    # which was asked there.
    #
    # The new inbox is the team's. It is not given to the account's AI agent:
    # an administrator chooses it for the agent as any other inbox.
    #
    # Answers the connection, or raises Refusal.
    class Connect
      INBOX_NAME = '%<platform>s · %<shop>s'
      NAME_LIMIT = 255
      # The platform's clock and ours may differ: what was written this shortly
      # before the connection is new, not the shop's past.
      CLOCK_DIFFERENCE = 2.minutes

      def self.call(...)
        new(...).call
      end

      def initialize(account:, platform:, name:, credentials:, expires_on: nil)
        @account = account
        @platform = platform.to_s
        # The database takes no NUL in a text.
        @name = name.to_s.delete("\u0000").strip.first(NAME_LIMIT)
        @credentials = credentials
        @expires_on = expires_on
      end

      def call
        raise Refusal, :platform_not_offered unless Marketplaces.offered?(@platform)
        raise Refusal, :authorization_needed if Marketplaces.adapter_class(@platform).oauth?
        raise Refusal.new(:field_missing, field: 'name') if @name.empty?

        key = EnteredKey.new(platform: @platform, credentials: @credentials, expires_on: @expires_on)
        save(key, key.check!)
      end

      # `key`: an EnteredKey or a GrantedAccess the platform took.
      def save(key, identity, options: {})
        now = Time.current
        Refusal.when_taken do
          Inclamo::MarketplaceConnection.transaction do
            connection = Inclamo::MarketplaceConnection.create!(
              account: @account, platform: @platform, name: @name, external_account_id: identity.external_account_id, options: options,
              started_at: now - CLOCK_DIFFERENCE, connected_at: now, last_success_at: now, **key.attributes(identity)
            )
            connection.update!(inbox: make_inbox)
            connection.remember_dialogs!(identity.dialogs)
            connection.make_feeds_due!
            connection
          end
        end
      end

      private

      # No webhook: the helpdesk itself sends the replies to the platform.
      def make_inbox
        channel = Channel::Api.create!(account: @account, hmac_mandatory: true)
        title = Marketplaces.name_in(@account.locale, Marketplaces.adapter_class(@platform).title)
        inbox = @account.inboxes.create!(name: format(INBOX_NAME, platform: title, shop: @name).first(NAME_LIMIT), channel: channel)
        # People conversations can be assigned to; whom else to add is the team's choice.
        inbox.add_members(@account.administrators.pluck(:id))
        inbox
      end
    end
  end
end
