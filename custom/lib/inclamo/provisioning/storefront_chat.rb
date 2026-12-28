# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The store's storefront chat (capability app-storefront-chat, contract in
    # docs/app-storefront-chat.md): one website inbox per provisioned account,
    # which the store app shows on the storefront through its own theme
    # extension. Which inbox it is is kept on the store's row, so the team may
    # rename it and keep website inboxes of their own.
    #
    # The inbox is an ordinary website inbox: Chatwoot's defaults, but for the
    # few of StorefrontChatSettings. No request of the app changes anything of
    # it after it is made but its website address, which follows the store until
    # the team sets its own (StorefrontAddress). No agent bot is attached here:
    # an inbox made while the account's AI agent is connected is then given to
    # the agent by Inclamo::Ai::ChangeInboxes (capability agent-inbox-selection).
    class StorefrontChat
      # `address`: what came of the address the request named for an inbox that
      # existed (StorefrontAddress::Result); nil when it named none.
      Result = Struct.new(:row, :inbox, :outcome, :address, keyword_init: true)

      # The request cannot be served for this store; `code` is the contract's.
      class Refused < StandardError
        STATUSES = { 'no_account' => :not_found, 'no_storefront_chat' => :not_found, 'account_suspended' => :conflict }.freeze

        attr_reader :code

        def initialize(code)
          @code = code
          super
        end

        def status
          STATUSES.fetch(code)
        end
      end

      # Makes the storefront inbox of an account that has none. The caller
      # holds the store's row (its lock, or the transaction that inserted it).
      # `website_url` is the storefront's address, kept as the one last named
      # for the store; the store's own Shopify address when none is given.
      def self.create!(row, account, website_url = nil)
        address = website_url.presence || StorefrontAddress.shopify(row.shop_domain)
        channel = Channel::WebWidget.create!(account_id: account.id, website_url: address, **StorefrontChatSettings.of_channel)
        inbox = account.inboxes.create!(name: account.name, channel: channel, **StorefrontChatSettings.of_inbox(account))
        # People conversations can be assigned to; whom else to add is the team's choice.
        inbox.add_members(account.administrators.pluck(:id))
        row.storefront_url = website_url if website_url.present?
        row.update!(storefront_inbox: inbox)
        inbox
      end

      # What the store has now, for the status call: the row and its inbox.
      def self.find(shop_domain)
        row = Provisioning.store_domain(shop_domain) && ProvisionedAccount.for_store(shop_domain)
        raise Refused, 'no_account' unless row&.account
        raise Refused, 'no_storefront_chat' unless row.storefront_inbox

        Result.new(row: row, inbox: row.storefront_inbox)
      end

      def initialize(shop_domain, website_url: nil)
        @shop_domain = shop_domain
        @website_url = website_url
      end

      # Finds the store's storefront inbox, and gives it the address the
      # request named unless the team set its own, or makes it. The row is
      # locked, so two requests arriving together end with one inbox. Safe to
      # repeat.
      def call
        row = Provisioning.store_domain(@shop_domain) && ProvisionedAccount.for_store(@shop_domain)
        raise Refused, 'no_account' unless row&.account

        result = row.with_lock do
          account = row.account
          # The store's erasure began while this request waited for the row.
          raise Refused, 'no_account' unless account
          raise Refused, 'account_suspended' if row.suspended? || account.suspended?

          inbox = row.storefront_inbox
          next Result.new(row: row, inbox: inbox, outcome: 'existed', address: named(row)) if inbox

          Result.new(row: row, inbox: self.class.create!(row, account, @website_url), outcome: 'created')
        end
        # Once the new inbox is committed, so that nothing the agent's side
        # does can undo it.
        Ai::ChangeInboxes.add_storefront_inbox(result.row.account, result.inbox) if result.outcome == 'created'
        StorefrontAddress.announce(result.address)
        result
      end

      private

      def named(row)
        StorefrontAddress.name!(row, @website_url) if @website_url.present?
      end
    end
  end
end
