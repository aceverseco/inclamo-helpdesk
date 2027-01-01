# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # TikTok Shop's entry in Inclamo::ExternalChannels: what the shared places
    # of the helpdesk need to know about a TikTok Shop inbox.
    class ExternalChannel
      def self.for_inbox(inbox)
        new(inbox) if Mapping.tiktok_inbox?(inbox)
      end

      def self.buyer?(contact)
        Inclamo::TiktokShopConnection.exists?(inbox_id: ContactInbox.where(contact_id: contact.id).select(:inbox_id))
      end

      def initialize(inbox)
        @inbox = inbox
      end

      def platform
        CHANNEL
      end

      def channel(_conversation)
        CHANNEL
      end

      def send_service
        SendService
      end

      # A TikTok Shop buyer's orders are TikTok's (docs/ai-connector.md §5.5).
      def store_refusal
        'tiktok_shop_conversation'
      end

      def panel_state
        CHANNEL
      end

      # Nothing is held back in a TikTok Shop inbox.
      def allows?(_what)
        true
      end

      # The shop's tokens are erased before its inbox goes, so nothing is
      # received or sent for it afterwards. The inbox's conversations are
      # deleted with it, so none is handed over.
      def inbox_deleted!
        Inclamo::TiktokShopConnection.where(inbox_id: @inbox.id).find_each do |connection|
          connection.disconnect!('inbox_deleted', hand_over: false) if connection.connected? || connection.access_token.present?
        end
      end
    end
  end
end
