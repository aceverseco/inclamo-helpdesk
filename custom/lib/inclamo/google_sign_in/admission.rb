# frozen_string_literal: true

module Inclamo
  module GoogleSignIn
    # Who the person Google names is here, and whether they come in. In this
    # order; the first that applies ends it:
    #   1. Google does not run the mailbox: :other_mailbox, asked before any
    #      user is looked for, so the answer says nothing about them;
    #   2. no user has the email, or the user belongs to no account:
    #      :no_account;
    #   3. the login page would refuse the user: :refused;
    #   4. the user has a second factor: :code_asked;
    #   5. an account of theirs requires one and they have none:
    #      :password_page, from where they set it up;
    #   6. anybody else: :signed_in.
    # A user who never confirmed the email is made safe first (Provisioning::
    # Claim), which can take accounts and a second factor from them, so 2 to 6
    # are asked after it. A refusal undoes that: the user stays as they were.
    # An invitation that waits for a person goes on waiting. Nothing is created,
    # and a confirmed user's password, accounts and roles stay.
    class Admission
      # `claimed`: what Claim did, nil for a user who was confirmed or refused.
      Result = Struct.new(:outcome, :user, :claimed, keyword_init: true)

      REFUSED = %i[no_account refused].freeze

      # How a user who may come in does so (4 to 6), from the login page and
      # from the sign-up page (WebsiteSignUp::Admission).
      def self.way_in(user)
        return :code_asked if user.mfa_enabled?

        user.mfa_enforcement_pending? ? :password_page : :signed_in
      end

      def initialize(identity)
        @identity = identity
      end

      def call
        return Result.new(outcome: :other_mailbox) unless @identity.google_mailbox?

        user = claimed = outcome = nil
        ActiveRecord::Base.transaction(requires_new: true) do
          user = Provisioning::Claim.user_of(@identity.email)
          claimed = Provisioning::Claim.new(user).call if user
          outcome = outcome_for(user)
          raise ActiveRecord::Rollback if REFUSED.include?(outcome)
        end
        Result.new(outcome: outcome, user: user, claimed: (claimed unless REFUSED.include?(outcome)))
      end

      private

      def outcome_for(user)
        return :no_account unless user && AccountUser.exists?(user_id: user.id)
        return :refused unless user.active_for_authentication?

        Admission.way_in(user)
      end
    end
  end
end
