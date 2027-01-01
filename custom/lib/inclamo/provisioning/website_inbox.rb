# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The website inbox a new account of a hosted helpdesk starts with: one
    # maker for every way such an account is made, so that all of them start the
    # same (capability default-website-widget): the store app's request
    # (StorefrontChat) and a website's (WebsiteAccountForProvedEmail). An inbox
    # made in the dashboard does not come here.
    #
    # Everything set here is a start and the team's to change; nothing sets it
    # again. Only what differs from the defaults of Chatwoot and of
    # WebsiteWidget is saved, so that the widget follows the account's language.
    module WebsiteInbox
      # The dark header. The voice button and its orb are blue beside a colour
      # this dark (orbColor.js of the widget).
      COLOR = '#1F2937'

      module_function

      # Makes the inbox at `website_url`, named after the account, with its
      # widget settings, or nothing. `store`: whether the account has a store,
      # which its starter buttons speak of.
      def create!(account, website_url:, store:)
        texts = WebsiteInboxTexts.in_language(account.locale, store: store)
        inbox = ActiveRecord::Base.transaction do
          channel = Channel::WebWidget.create!(account_id: account.id, website_url: website_url, widget_color: COLOR,
                                               welcome_title: texts&.fetch(:title), welcome_tagline: texts&.fetch(:tagline),
                                               **StorefrontChatSettings.of_channel)
          made = account.inboxes.create!(name: account.name, channel: channel, **StorefrontChatSettings.of_inbox(account))
          # People conversations can be assigned to; whom else to add is the team's choice.
          made.add_members(account.administrators.pluck(:id))
          WebsiteWidget.create!(account: account, inbox: made, settings: settings(texts))
          made
        end
        tell_of_no_texts(inbox, account) unless texts
        inbox
      end

      # Voice is the team's wish from the start. Whether visitors see the
      # button is decided each time a page loads (WebsiteWidget::Voice).
      def settings(texts)
        { 'voice' => true, 'starters' => texts&.fetch(:starters) }.compact
      end

      def tell_of_no_texts(inbox, account)
        Rails.logger.info("[inclamo] website inbox #{inbox.id} of account #{account.id} starts without a greeting and starters: no texts in #{account.locale}")
      end
    end
  end
end
