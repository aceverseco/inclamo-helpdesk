# frozen_string_literal: true

module Inclamo
  module ExternalChannels
    # Chatwoot's SendReplyJob sends an outgoing message of an API inbox as an
    # email notification only (app/jobs/send_reply_job.rb). A reply in an
    # external channel's inbox goes to its platform instead, by the entry's
    # send service; every other inbox keeps Chatwoot's route. Prepended to
    # SendReplyJob by custom/config/overlay.rb.
    module SendReplyRouting
      def perform(message_id)
        message = Message.find_by(id: message_id)
        entry = ExternalChannels.for(message&.inbox)
        return super unless entry

        external_channel_send(entry, message)
      end

      private

      # Sends the message to the buyer on the platform, after the translation
      # step Chatwoot's job runs before every channel's send.
      def external_channel_send(entry, message)
        Captain::Conversation::AgentMessageTranslationService.new(message: message).perform if message.content_attributes['translation_pending']

        entry.send_service.new(message: message).perform
      end
    end
  end
end
