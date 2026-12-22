# frozen_string_literal: true

module Inclamo
  module Comments
    # Deletes a published public reply on the platform before Chatwoot blanks
    # its message (MessageDeletion). Raises NotAllowed when the platform refuses
    # or does not answer: the message then stays. Returns when there is nothing
    # to delete on the platform.
    class ReplyDeletion
      def initialize(message:, user:)
        @message = message
        @user = user
      end

      def perform; end
    end
  end
end
