# frozen_string_literal: true

module Inclamo
  module Comments
    # Publishes a team member's message in a comments conversation as a public
    # reply under the comment it answers (capability social-comments). Called by
    # the send job for every outgoing message of a comments inbox
    # (Inclamo::TiktokShop::SendReplyRouting); what is not published is marked as
    # not sent, with the reason.
    class ReplyService
      def initialize(message:)
        @message = message
      end

      def perform
        return if @message.private? || !(@message.outgoing? || @message.template?)

        fail_message(:not_available)
      end

      private

      # The reason is stored on the message, in the account's language.
      def fail_message(code, **)
        text = I18n.t("inclamo.comments.replies.send_errors.#{code}", locale: Mapping.locale(@message.account), **)
        Messages::StatusUpdateService.new(@message, 'failed', text).perform
      end
    end
  end
end
