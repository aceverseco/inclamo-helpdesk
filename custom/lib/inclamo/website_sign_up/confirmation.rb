# frozen_string_literal: true

module Inclamo
  module WebsiteSignUp
    # The account of a person who opened the link in the letter, chose a password
    # and accepted the terms the page showed by sending it. The link has proved
    # the mailbox and nothing else: who they are here is asked now, under the lock
    # of the class that makes the account, and not remembered from the request;
    # and whoever asked for the letter may have been a stranger, so it is this
    # press that accepts, and its moment that is recorded. In this order; the
    # first that applies ends it:
    #   1. the link is unknown or too old: :link_too_old; or it was used:
    #      :link_used, such as by a second press of the button;
    #   2. the page did not show the terms of today: :terms_changed;
    #   3. the helpdesk does not take the password: :password_refused;
    #   4. a user has confirmed the e-mail, such as one the store app made in the
    #      meantime, or a press at the same moment: :known. The password is not
    #      set on them;
    #   5. their mailbox has a website account under another spelling: :known;
    #   6. today's accounts are made: :too_many_today, and the operator is told;
    #   7. an account is made for them, with that password. A user nobody
    #      confirmed is made safe first and stays where they were invited to.
    # After 7 they come in (:signed_in), unless an account they were invited to
    # requires a second factor (:second_factor): the login page leads them to set
    # it up. After :known they sign in there as well. All three use the link up;
    # any other end leaves it, also :not_made, which is whatever else went wrong.
    class Confirmation
      # `lacking`: what a refused password lacks (PasswordRules); `made`: whether
      # the account was made now.
      Result = Struct.new(:outcome, :user, :made, :lacking, keyword_init: true)

      # Nil for a link that is unknown, used or too old.
      attr_reader :registration

      # `terms_version` is the one the page showed.
      def initialize(secret, password, terms_version)
        @secret = secret
        @password = password.is_a?(String) ? password : ''
        @terms = { version: terms_version, accepted_at: Time.current }
        @registration = Registration.of_link(secret)
      end

      def call
        return Result.new(outcome: Registration.missing(@secret)) unless registration
        return Result.new(outcome: :terms_changed) if @terms[:version] != WebsiteSignUp.terms_version
        return password_refused unless PasswordRules.taken?(@password, registration.email)

        own = account_of_their_own
        user = own.user.reload
        Admission.open_first(own.account, user)
        used_up(GoogleSignIn::Admission.way_in(user) == :signed_in ? :signed_in : :second_factor, user: user, made: own.made?)
      rescue Provisioning::WebsiteAccountForProvedEmail::ConfirmedBefore
        used_up(:known)
      rescue Admission::NotMade => e
        not_made(e.outcome)
      rescue StandardError => e
        WebsiteSignUp.note_failure(e)
        Result.new(outcome: :not_made)
      end

      private

      def password_refused
        Result.new(outcome: :password_refused, lacking: PasswordRules.lacking(@password))
      end

      # They are called by their e-mail until they give a name.
      def account_of_their_own
        maker = Provisioning::WebsiteAccountForProvedEmail.new(
          email: registration.email, website_url: registration.website, language: registration.language, made_via: 'email',
          terms: @terms, password: @password
        )
        maker.call do
          # Its lock comes first: of two spellings of one mailbox at the same
          # moment the second then finds the account of the first.
          full = DailyLimit.reached?
          raise Admission::NotMade, :known if WebsiteAccount.of_mailbox(registration.email)
          raise Admission::NotMade, :too_many_today if full
        end
      end

      def used_up(outcome, **)
        Registration.use_up(@secret)
        Result.new(outcome: outcome, **)
      end

      def not_made(outcome)
        return used_up(:known) if outcome == :known

        DailyLimit.alarm
        Result.new(outcome: outcome)
      end
    end
  end
end
