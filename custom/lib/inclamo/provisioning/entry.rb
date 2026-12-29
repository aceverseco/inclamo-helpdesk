# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The store app asks to let a Shopify staff member into the store's
    # account without a helpdesk password (docs/app-admin-entry.md). The app
    # says who the person is; this decides whether they get in and, if so,
    # makes the one-time address (EntryPass) that signs them in.
    #
    # Who gets in, in this order; the first failure ends it:
    #   1. the store has an account, else no_account (also while it is being
    #      erased: its row names no account then);
    #   2. the account is not suspended, else account_suspended;
    #   3. a user has the email and is a member of that account, else
    #      not_a_user: one answer for an unknown email and for a user of
    #      another account;
    #   4. the user has no second factor and none is required of them by an
    #      account they belong to, else two_factor: this way in does not ask
    #      for the code;
    #   5. Chatwoot would let the user sign in, else not_a_user.
    # A user who never confirmed the email (somebody added them before people
    # were asked first, or registered it) is made safe and confirmed (Claim)
    # before 4 and 5 are asked: neither a second factor on such a user nor a
    # place in another account that asks for one is known to be theirs. A
    # refusal undoes that, so a letter they have still works.
    # Nothing is created: no user, no membership, no account.
    class Entry
      # `claimed`: what Claim did, nil for a user who was confirmed.
      Result = Struct.new(:outcome, :status, :body, :user_id, :account_id, :claimed, keyword_init: true)

      # The refusals the app may show as they are (contract §3).
      REFUSALS = {
        not_a_user: [:forbidden, 'entry_not_a_user',
                     "This email is not a user of this helpdesk account. Ask the account's administrator to invite you."],
        two_factor: [:forbidden, 'entry_two_factor',
                     "Two-factor authentication is on for this user. Sign in on the helpdesk's login page with your password and code."],
        account_suspended: [:forbidden, 'entry_suspended', 'This helpdesk account is suspended.'],
        no_account: [:not_found, 'entry_no_account', nil]
      }.freeze

      def initialize(shop_domain, raw_body)
        @shop_domain = shop_domain
        @raw_body = raw_body
      end

      # Raises Payload::Invalid for a body that does not read.
      def call
        email = EntryPayload.new(@raw_body).email
        row = ProvisionedAccount.for_store(@shop_domain)
        account = row&.account
        return refusal(:no_account) unless account
        return refusal(:account_suspended) if !row.active? || account.suspended?

        user, claimed, refused = admit(email, account)
        refused ? refusal(refused, user) : given(user, account, claimed)
      end

      private

      # The user with the email, what Claim did and why they are refused. It is
      # one transaction, and a refusal leaves the user as they were.
      def admit(email, account)
        user = claimed = refused = nil
        ActiveRecord::Base.transaction(requires_new: true) do
          user = Claim.user_of(email)
          refused = :not_a_user unless member?(user, account)
          claimed = Claim.new(user, account: account).call unless refused
          refused ||= refused_as(user)
          raise ActiveRecord::Rollback if refused
        end
        [user, (claimed unless refused), refused]
      end

      def member?(user, account)
        user.present? && AccountUser.exists?(account_id: account.id, user_id: user.id)
      end

      def refused_as(user)
        return :two_factor if user.mfa_enabled? || user.mfa_enforcement_pending?

        :not_a_user unless user.active_for_authentication?
      end

      def given(user, account, claimed)
        Result.new(outcome: 'entry_given', status: :ok, user_id: user.id, account_id: account.id, claimed: claimed,
                   body: { contract: CONTRACT, entry_url: EntryPass.issue(user, account), expires_in: EntryPass::LIFETIME })
      end

      def refusal(code, user = nil)
        status, outcome, message = REFUSALS.fetch(code)
        Result.new(outcome: outcome, status: status, user_id: user&.id, body: { error: code.to_s, message: message }.compact)
      end
    end
  end
end
