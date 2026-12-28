# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The website inbox a new account of a hosted helpdesk starts with: one
    # maker for every way such an account is made, so that all of them start the
    # same. Today that is the store app's (StorefrontChat).
    module WebsiteInbox
      module_function

      # An ordinary website inbox at `website_url`, named after the account:
      # Chatwoot's defaults, but for StorefrontChatSettings. All of it is made
      # or nothing.
      def create!(account, website_url:)
        ActiveRecord::Base.transaction do
          channel = Channel::WebWidget.create!(account_id: account.id, website_url: website_url, **StorefrontChatSettings.of_channel)
          inbox = account.inboxes.create!(name: account.name, channel: channel, **StorefrontChatSettings.of_inbox(account))
          # People conversations can be assigned to; whom else to add is the team's choice.
          inbox.add_members(account.administrators.pluck(:id))
          inbox
        end
      end
    end
  end
end
