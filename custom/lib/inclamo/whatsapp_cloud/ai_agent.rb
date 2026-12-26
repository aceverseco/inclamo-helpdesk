# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Whether the AI agent may be given a WhatsApp number. Closed unless the
    # operator names the account: elsewhere people answer WhatsApp, and an
    # administrator reads nothing of an AI there. Inclamo::Ai::InboxChoice asks.
    module AiAgent
      ACCOUNTS_VARIABLE = 'INCLAMO_WHATSAPP_AI_ACCOUNTS'

      def self.offered_to?(account_id)
        NamedAccounts.include?(ACCOUNTS_VARIABLE, account_id)
      end

      # A number of Meta's Cloud API, of 360dialog, or one connected through Twilio.
      def self.number?(inbox)
        inbox.channel_type == 'Channel::Whatsapp' || (inbox.channel_type == 'Channel::TwilioSms' && inbox.channel.whatsapp?)
      end
    end
  end
end
