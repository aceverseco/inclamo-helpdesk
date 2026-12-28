# frozen_string_literal: true

# Retry of a reply that leaves for another platform (Inclamo::ExternalChannels).
# Its channel is told before the message says "sent" again, so that the message
# does not say so for ever if the process stops before the reply is queued.
# Prepended through the extension hook at the end of Chatwoot's controller.
module Custom::Api::V1::Accounts::Conversations::MessagesController
  private

  def claim_message_retry
    Inclamo::ExternalChannels.reply_written!(message) if message.failed?
    super
  end
end
