# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # Prepended to the mailers whose letters go to people outside an account
    # (custom/config/overlay.rb): a letter counts at the moment it goes to the mail
    # server, once for each receiver. An answer the visitor has read in the chat by
    # then is no letter and costs nothing, and one the server did not take counts
    # when it is tried again.
    #
    # A letter there is no room for in the account's number, and an answer from the
    # chat to one more address than its visitor's network has (OneNetwork), is not
    # sent, and the log says so. An answer somebody waits for shows it as well: one
    # from an inbox of e-mail as every answer that failed
    # (Email::SendOnEmailService), and one from a chat by a private note, the first
    # of a day in its conversation. So does one from a chat that cannot be a letter,
    # for the domain Chatwoot writes into its Message-ID is set nowhere: once in its
    # conversation.
    module Receivers
      extend ActiveSupport::Concern

      CHAT_ANSWERS = %w[reply_with_summary reply_without_summary].freeze
      # Of Kinds, by the mailers' actions.
      KINDS = { 'conversation_transcript' => 'transcripts', 'send_cname_instructions' => 'invitations' }
              .merge(['email_reply', *CHAT_ANSWERS].index_with('answers')).freeze
      TOLD = 'INCLAMO_ACCOUNT_LETTERS_TOLD::%<conversation_id>d'

      prepended do
        around_deliver :inclamo_count_letter
      end

      private

      def inclamo_count_letter
        account = (@portal || @conversation)&.account
        letters = inclamo_letters
        return yield if letters.zero? || !AccountLetters.limit(account)
        return inclamo_refuse('answer_not_sent_to_network') if CHAT_ANSWERS.include?(action_name) && !OneNetwork.take(@conversation)

        kind = KINDS.fetch(action_name)
        return inclamo_refuse('answer_not_sent') unless account.reserve_email_send_capacity(letters, kind: kind)

        begin
          yield
        rescue StandardError
          account.give_back_email_send_capacity(letters, kind: kind)
          raise
        end
      end

      # None by a mail server of the inbox's own, and none where the mailer made
      # no letter.
      def inclamo_letters
        @options&.key?(:delivery_method) ? 0 : Array(message.destinations).size
      end

      def inclamo_refuse(note)
        raise CustomExceptions::Account::EmailLimitExceeded.new({}) if action_name == 'email_reply'
        return unless CHAT_ANSWERS.include?(action_name)

        told = format(TOLD, conversation_id: @conversation.id)
        return if ::Redis::Alfred.exists?(told)

        inclamo_tell(inclamo_note(note))
        ::Redis::Alfred.set(told, 1, ex: OperatorAlarm.rest_of_the_day)
      end

      def prepare_mail(*)
        return super if @account.inbound_email_domain.present? || CHAT_ANSWERS.exclude?(action_name) || !AccountLetters.limit(@account)

        note = inclamo_note('no_email_for_answers')
        inclamo_tell(note) unless @conversation.messages.exists?(private: true, content: note)
      end

      def inclamo_note(name)
        I18n.t("inclamo.account_letters.#{name}", locale: locale_from_account(@conversation.account) || I18n.default_locale)
      end

      def inclamo_tell(note)
        Messages::MessageBuilder.new(nil, @conversation, { content: note, private: true }).perform
      end
    end
  end
end
