# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # What the operator opens account by account: a variable of the environment
    # holds ids separated by commas, or `*` for all; empty means nobody.
    module NamedAccounts
      def self.include?(variable, account_id)
        accounts = ENV.fetch(variable, '').split(',').map(&:strip).compact_blank
        account_id.present? && (accounts.include?('*') || accounts.include?(account_id.to_s))
      end

      # The account a dashboard page is opened for; nil for every other page.
      def self.of_page(request)
        request&.path.to_s[%r{\A/app/accounts/(\d+)(?:/|\z)}, 1]
      end
    end
  end
end
