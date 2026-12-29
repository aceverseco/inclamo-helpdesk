# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The link with which a person nobody has given a password sets their first
    # one. It signs in whoever opens it, so it goes to the store app's answer,
    # to the operator's screen or to the browser of a person who came in with
    # Google, and never to a log.
    module PasswordLink
      module_function

      # The helpdesk's own password page with a Devise reset token made now:
      # single use, and valid for the installation's `reset_password_within`.
      # It replaces the one made before it.
      def make(user)
        token = user.send(:set_reset_password_token)
        "#{Provisioning.helpdesk_url}/app/auth/password/edit?#{{ reset_password_token: token }.to_query}"
      end

      # No session was ever given to them: the login page counts its sign-ins
      # (Devise's sign_in_count), and every session, the password page's
      # included, is a token of the user.
      def never_signed_in?(user)
        user.sign_in_count.to_i.zero? && user.tokens.blank?
      end
    end
  end
end
