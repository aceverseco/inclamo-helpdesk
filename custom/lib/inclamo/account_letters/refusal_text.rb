# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # Prepended to CustomExceptions::Account::EmailLimitExceeded
    # (custom/config/overlay.rb): it is said in the language of the account it was
    # raised in. Chatwoot looks for the words once that is left again.
    module RefusalText
      attr_reader :message

      def initialize(data)
        super
        @message = I18n.t('errors.account.email_limit_exceeded')
      end
    end
  end
end
