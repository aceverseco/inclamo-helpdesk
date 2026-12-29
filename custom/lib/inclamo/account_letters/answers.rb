# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # Prepended to Messages::SendEmailNotificationService (custom/config/overlay.rb),
    # which queues the letter with an answer from a chat for two minutes later.
    # Whether the account has a letter left is asked then (Receivers), when it is
    # known whether the visitor still waits for one.
    module Answers
      private

      def should_send_email_notification?
        return super unless AccountLetters.limit(message.account)

        message.email_notifiable_message? && message.conversation.contact.email.present? && email_reply_enabled?
      end
    end
  end
end
