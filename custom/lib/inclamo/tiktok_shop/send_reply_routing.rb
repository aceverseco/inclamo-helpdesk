# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # Chatwoot's SendReplyJob sends an outgoing message of an API inbox as an
    # email notification only (app/jobs/send_reply_job.rb). A TikTok Shop
    # inbox's replies go to TikTok instead; every other inbox keeps Chatwoot's
    # route. Prepended to SendReplyJob by custom/config/overlay.rb.
    module SendReplyRouting
      def perform(message_id)
        message = Message.find_by(id: message_id)
        return super unless message && Inclamo::TiktokShop::Mapping.tiktok_inbox?(message.inbox)

        tiktok_send(message)
      end

      private

      # Sends the message to the buyer on TikTok. Not built yet: a TikTok
      # Shop inbox's reply goes nowhere, and in particular not by email.
      def tiktok_send(_message)
        nil
      end
    end
  end
end
