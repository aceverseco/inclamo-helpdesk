# frozen_string_literal: true

module Inclamo
  module WebsiteSignUp
    # Whether the helpdesk takes a new person's password, by the rules a user's
    # password has everywhere in it, and what it lacks. The rules' own messages
    # are in English only, so the page has words of its own for them.
    #
    # A user is only made to be asked about a password whose form is right:
    # giving them one hashes it, which costs the helpdesk far more than sending
    # it costs anybody.
    module PasswordRules
      PARTS = { capital: /[A-Z]/, small: /[a-z]/, digit: /[0-9]/, sign: /[ -~&&[^A-Za-z0-9]]/ }.freeze

      module_function

      def taken?(password, email)
        return false if lacking(password).any?

        user = User.new(name: email, email: email, password: password)
        user.valid?
        !user.errors.key?(:password)
      end

      # The names of the page's texts for what a refused password lacks.
      def lacking(password)
        lacking = PARTS.reject { |_name, pattern| pattern.match?(password) }.keys
        lacking.unshift(:length) unless Devise.password_length.cover?(password.length)
        lacking.push(:other_letters) unless password.match?(/\A[ -~]*\z/)
        lacking
      end

      # For the page's notice, in the page's language.
      def in_words(lacking)
        length = Devise.password_length
        lacking.to_a.map { |part| I18n.t("inclamo.website_sign_up.password_parts.#{part}", min: length.min, max: length.max) }.join(', ')
      end
    end
  end
end
