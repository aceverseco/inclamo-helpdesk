# frozen_string_literal: true

module Inclamo
  module WebsiteSignUp
    # Who came back from Google to the sign-up page's attempt, and the account
    # they get. In this order; the first that applies ends it:
    #   1. sign-up was closed while they were away: :closed;
    #   2. Google does not run the mailbox: :other_mailbox, asked before any user
    #      is looked for, so the answer says nothing about them. A former
    #      employee may still have a Google account over a shop's address; as a
    #      user here they would wait to be made the administrator of that shop's
    #      store;
    #   3. the login page would refuse the user: :refused;
    #   4. they have an account of their own: nothing is made;
    #   5. the address is a throw-away one or of a domain the operator blocked:
    #      :throw_away;
    #   6. today's accounts are made: :too_many_today, and the operator is told;
    #   7. an account is made for them, for the website and in the language they
    #      gave on the page.
    # After 4 and 7 they come in as from the login page (GoogleSignIn::
    # Admission.way_in), to their own account.
    #
    # What makes a user nobody confirmed safe, what an account of one's own is
    # and that all of it is made or nothing is the class's that makes the
    # account (Provisioning::WebsiteAccountForProvedEmail).
    class Admission
      # `made`: whether the account was made now. The controller asks both ways
      # in for `claimed`; that class has recorded it here already.
      Result = Struct.new(:outcome, :user, :made, :claimed, keyword_init: true)

      # Raised where nothing is made yet, so nothing is left.
      class NotMade < StandardError
        attr_reader :outcome

        def initialize(outcome)
          @outcome = outcome
          super(outcome.to_s)
        end
      end

      # `carried` is what the page gave the attempt (Form#carried), with string
      # keys.
      def initialize(identity, carried)
        @identity = identity
        @carried = carried
      end

      def call
        refusal = refused_before
        return Result.new(outcome: refusal) if refusal

        own = account_of_their_own
        user = own.user.reload
        open_first(own.account, user)
        Result.new(outcome: GoogleSignIn::Admission.way_in(user), user: user, made: own.made?)
      rescue NotMade => e
        DailyLimit.alarm if e.outcome == :too_many_today
        Result.new(outcome: e.outcome)
      rescue StandardError => e
        # The class only: the database's message may hold the email.
        Rails.logger.error("[inclamo sign-up] no account was made: #{e.class}")
        Result.new(outcome: :not_made)
      end

      private

      def refused_before
        return :closed unless WebsiteSignUp.open?
        return :other_mailbox unless @identity.google_mailbox?

        :refused if login_page_refuses?
      end

      # One who never confirmed the email is not refused for that: the word of
      # Google confirms it.
      def login_page_refuses?
        user = User.find_by(email: @identity.email)
        user.present? && user.confirmed? && !user.active_for_authentication?
      end

      def account_of_their_own
        # Asked before the transaction: it may look the domain up.
        throw_away = throw_away?
        maker = Provisioning::WebsiteAccountForProvedEmail.new(
          email: @identity.email, name: @identity.name, website_url: @carried.fetch('website'), language: @carried.fetch('language'),
          made_via: 'google', terms: { version: @carried.fetch('terms_version'), accepted_at: Time.zone.parse(@carried.fetch('terms_accepted_at')) }
        )
        maker.call do
          raise NotMade, :throw_away if throw_away
          raise NotMade, :too_many_today if DailyLimit.reached?
        end
      end

      # Chatwoot's own check of a registration's address: throw-away services,
      # and the domains the operator blocked.
      def throw_away?
        Account::SignUpEmailValidationService.new(@identity.email).perform
        false
      rescue CustomExceptions::Account::InvalidEmail
        true
      end

      # As a visit to the account does it, so they see it before those they were
      # invited to, also when a second factor is asked for first.
      def open_first(account, user)
        user.account_users.find_by!(account_id: account.id).update!(active_at: Time.current)
      end
    end
  end
end
