# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # Prepended to ConversationReplyMailer (custom/config/overlay.rb): one letter
    # to several people counts for each of them. Whoever asks for a transcript or
    # queues an answer from a widget has counted one; an answer from an inbox of
    # e-mail is counted by nobody, so all of it counts here. A letter there is no
    # room for is not sent: the answer from an inbox of e-mail shows why, as every
    # answer that failed (Email::SendOnEmailService), and for the others there is
    # a line in the log.
    module Receivers
      ADDRESSES = [:to, :cc, :bcc].freeze

      def mail(headers = {}, &)
        return super if headers[:delivery_method] || inclamo_room_for?(headers.values_at(*ADDRESSES))
        raise CustomExceptions::Account::EmailLimitExceeded.new({}) if action_name == 'email_reply'
      end

      private

      # Each value is an address, several in one text, or a list of either.
      def inclamo_room_for?(values)
        letters = values.flatten.sum { |value| value.to_s.count('@') }
        letters -= 1 unless action_name == 'email_reply'
        letters < 1 || @account.reserve_email_send_capacity(letters)
      end
    end
  end
end
