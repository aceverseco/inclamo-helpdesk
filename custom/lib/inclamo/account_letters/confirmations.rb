# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # Prepended to User (custom/config/overlay.rb): the letters that ask somebody
    # to confirm an address. The first one to a person who is added at once is
    # counted by Chatwoot (AgentBuilder); every other counts here, as does a new
    # password's for somebody who never confirmed the address: the same
    # invitation in other words. A person in several accounts has the letters of
    # any of them, so nobody of a store's account without a number is refused one.
    module Confirmations
      extend ActiveSupport::Concern

      prepended do
        validate :inclamo_letter_to_a_new_address, on: :update
      end

      def send_devise_notification(notification, *)
        super if notification != :confirmation_instructions || previously_new_record? || inclamo_letters?(:reserve_email_send_capacity)
      end

      private

      def send_reset_password_instructions_notification(token)
        super if confirmed? || inclamo_letters?(:reserve_email_send_capacity)
      end

      # Another address is saved only when the letter to it can go. A skipped
      # confirmation sends none.
      def inclamo_letter_to_a_new_address
        return if @bypass_confirmation_postpone || !will_save_change_to_email? || inclamo_letters?(:within_email_rate_limit?)

        errors.add(:base, I18n.t('errors.account.email_limit_exceeded'))
      end

      def inclamo_letters?(ask)
        accounts.empty? || accounts.any?(&ask)
      end
    end
  end
end
