# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # Chatwoot's SendReplyJob sends an outgoing message of an API inbox as an
    # email notification only (app/jobs/send_reply_job.rb). A TikTok Shop
    # inbox's replies go to TikTok instead (SendService), and a comments inbox's
    # are published under the post (Inclamo::Comments::ReplyService); every other
    # inbox keeps Chatwoot's route. Prepended to SendReplyJob by
    # custom/config/overlay.rb.
    module SendReplyRouting
      def perform(message_id)
        message = Message.find_by(id: message_id)
        return super unless message

        if Inclamo::TiktokShop::Mapping.tiktok_inbox?(message.inbox)
          translate_and_send(message, Inclamo::TiktokShop::SendService)
        elsif Inclamo::Comments::Mapping.comments_inbox?(message.inbox)
          translate_and_send(message, Inclamo::Comments::ReplyService)
        else
          super
        end
      end

      private

      # Sends the message through the overlay's own service, after the
      # translation step Chatwoot's job runs before every channel's send.
      def translate_and_send(message, service)
        Captain::Conversation::AgentMessageTranslationService.new(message: message).perform if message.content_attributes['translation_pending']

        service.new(message: message).perform
      end
    end
  end
end
