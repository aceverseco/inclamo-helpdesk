# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The store app's door to the AI agent of an account that belongs to a website
    # (capability website-account-agent-connection, docs/app-website-account.md,
    # part 3). The app names the account itself, and the agent starts in all its
    # website inboxes, or in none; the rest is the store's.
    class WebsiteAgentConnection < AgentConnection
      def initialize(account_id, client: Ai::ServiceClient.new)
        super(nil, client: client)
        @account_id = account_id
      end

      private

      def owner!
        row = WebsiteAccount.find_by(account_id: @account_id)
        refuse!('no_account') unless row&.account

        [row, row.account]
      end

      def suspended?(_row, account)
        account.suspended?
      end

      def inbox_ids_for(account)
        Ai::InboxChoice.free_website_ids(account)
      end
    end
  end
end
