# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # Prepended to AdministratorNotifications::AccountNotificationMailer
    # (custom/config/overlay.rb): the notice of an automation rule that was
    # turned off carries the rule's name, which is anybody's words.
    module RuleNotices
      def automation_rule_disabled(rule)
        super if rule.account.reserve_email_send_capacity
      end
    end
  end
end
