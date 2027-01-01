# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # Prepended to ConversationReplyMailer (custom/config/overlay.rb), whose
    # letters Chatwoot sends from the account's support address, as the account
    # wrote it. Of an account that belongs to a website, whatever goes by the
    # installation's mail server goes from the installation's address: under the
    # names the account shows, and with its support address as the one to answer.
    module Sender
      def mail(headers = {}, &)
        return super if headers.key?(:delivery_method) || !AccountLetters.of_a_website?(@account)

        super(headers.merge(from: sender_name(default_sender_email_address).squish, reply_to: inclamo_answers_to || headers[:reply_to]), &)
      end

      private

      # Its own support address, unless the inbox reads its mail where it arrives.
      def inclamo_answers_to
        own = @account[:support_email].presence
        sender_name(parse_email(own)).squish if own && !email_imap_enabled?
      end
    end
  end
end
