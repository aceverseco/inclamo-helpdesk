# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # Prepended to the mailers that write for an account (custom/config/overlay.rb):
    # a letter counts at the moment it goes to the mail server, once for each
    # receiver. An answer the visitor has read in the chat by then is no letter
    # and costs nothing, and one the server did not take counts when it is tried
    # again.
    #
    # A letter there is no room for is not sent, and the log says so. An answer
    # somebody waits for shows it as well: one from an inbox of e-mail as every
    # answer that failed (Email::SendOnEmailService), and one from a chat by a
    # private note, the first of a day in its conversation.
    module Receivers
      extend ActiveSupport::Concern

      CHAT_ANSWERS = %w[reply_with_summary reply_without_summary].freeze
      ANSWERS = ['email_reply', *CHAT_ANSWERS].freeze
      # The file of an export goes to whoever asked for it and to nobody else.
      NOT_COUNTED = 'contact_export_complete'
      TOLD = 'INCLAMO_ACCOUNT_LETTERS_TOLD::%<conversation_id>d'

      prepended do
        around_deliver :inclamo_count_letter
      end

      private

      def inclamo_count_letter
        account = (@portal || @conversation)&.account || Current.account
        letters = inclamo_letters
        return yield if letters.zero?
        return inclamo_refuse(account) unless account.reserve_email_send_capacity(letters, answer: ANSWERS.include?(action_name))

        begin
          yield
        rescue StandardError
          account.give_back_email_send_capacity(letters)
          raise
        end
      end

      # None by a mail server of the inbox's own, and none where the mailer made
      # no letter.
      def inclamo_letters
        return 0 if @options&.key?(:delivery_method) || action_name == NOT_COUNTED

        Array(message.destinations).size
      end

      def inclamo_refuse(account)
        raise CustomExceptions::Account::EmailLimitExceeded.new({}) if action_name == 'email_reply'
        return unless CHAT_ANSWERS.include?(action_name)

        told = format(TOLD, conversation_id: @conversation.id)
        return if ::Redis::Alfred.exists?(told)

        note = I18n.t('inclamo.account_letters.answer_not_sent', locale: locale_from_account(account) || I18n.default_locale)
        Messages::MessageBuilder.new(nil, @conversation, { content: note, private: true }).perform
        ::Redis::Alfred.set(told, 1, ex: OperatorAlarm.rest_of_the_day)
      end
    end
  end
end
