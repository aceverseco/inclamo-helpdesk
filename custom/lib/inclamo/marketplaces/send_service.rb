# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # A reply in the inbox of a shop on a marketplace, sent by SendReplyJob
    # through ExternalChannels::SendReplyRouting. Replies do not leave for a
    # marketplace yet, so each is marked as failed with the reason: a person
    # must not take it for sent.
    class SendService < ::Base::SendOnChannelService
      private

      def channel_class
        ::Channel::Api
      end

      def perform_reply
        ::Messages::StatusUpdateService.new(message, 'failed', reason).perform
      end

      def reason
        entry = ExternalChannels.for(inbox)
        platform = Marketplaces.adapter_class(entry&.platform)&.title || entry&.platform
        key = 'inclamo.marketplaces.send_errors.not_built'
        I18n.t(key, locale: message.account.locale, platform: platform, default: I18n.t(key, locale: :en, platform: platform))
      end
    end
  end
end
