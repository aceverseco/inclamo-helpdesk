# frozen_string_literal: true

module Inclamo
  module Provisioning
    # "The store has an account": creates the store's account with the named
    # person as administrator, finds the one it has, or restores a suspended
    # one. Safe to repeat and safe to run twice at once. The app's address for
    # the store's key requests, when the request gives one, is kept on the
    # store's row in each case. A store whose account was erased, or is being
    # erased, gets a new and empty one (docs/app-store-erasure.md §3.4), and
    # restoring an account withdraws its scheduled erasure. The account's user
    # limit (Inclamo::UserLimit) is the one the request states, when it states
    # one, in each case. A named person whose user never confirmed the email is
    # made safe first (Claim), in the transaction that gives them the account.
    #
    # A request that sets up no password (`password_setup` false) states what
    # it states of an account the store uses, and does nothing to the named
    # person: they are not made safe, and a password link they have still works.
    class Provision
      # `admin_is_member`: whether the named person is a user of the account
      # once the request is done. `erasure_cancelled`: a scheduled erasure of
      # the restored account was withdrawn. `claimed`: what Claim did, nil when
      # the named person's user was new or confirmed.
      Result = Struct.new(:row, :account, :outcome, :admin_is_member, :password_setup_url, :erasure_cancelled, :claimed, keyword_init: true)

      ATTEMPTS = 3

      # A request the contract refuses after its body was read: answered `422`
      # with `code`, and nothing is created or changed.
      class Refused < StandardError
        attr_reader :code

        def initialize(code, message)
          @code = code
          super(message)
        end
      end

      def initialize(payload)
        @payload = payload
      end

      def call
        attempts = 0
        begin
          attempts += 1
          row = ProvisionedAccount.for_store(@payload.shop_domain)
          row ? existing(row) : create
        rescue ActiveRecord::RecordNotUnique
          # Another request made the row (or the user) first: it has committed
          # by the time the unique index refuses us, so read what it made.
          retry if attempts < ATTEMPTS
          raise
        end
      end

      private

      # The row goes in first. A second request for the same new store waits on
      # the unique index until this transaction ends, then finds the account.
      # The account's storefront inbox is made in the same transaction, so
      # there is never a new account without it; an account that existed or is
      # restored gets none here (docs/app-storefront-chat.md §2.1).
      def create
        ensure_account_in_use!(nil)
        ActiveRecord::Base.transaction(requires_new: true) do
          row = ProvisionedAccount.create!(shop_domain: @payload.shop_domain, state: 'active', store_access_url: @payload.store_access_url)
          user, no_password, claimed = administrator
          account = build_account(user)
          keep_user_limit(account)
          row.update!(account: account)
          StorefrontChat.create!(row, account)
          Result.new(row: row, account: account, outcome: 'created', admin_is_member: true, claimed: claimed,
                     password_setup_url: (password_link(user) if no_password))
        end
      end

      def existing(row)
        row.with_lock do
          ensure_account_in_use!(row)
          row.update!(store_access_url: @payload.store_access_url) if @payload.store_access_url
          next recreate(row) unless row.account
          row.active? ? existed(row, row.account) : restore(row, row.account)
        end
      end

      # An account that is made or restored is given to the named person, and a
      # request that sets up no password gives nobody anything. So it is refused
      # for a store without an account and for one whose account was suspended
      # when the app was removed, and changes nothing there: an erasure stays
      # scheduled. The store's next request that says nothing of a password
      # makes the account, or restores it.
      def ensure_account_in_use!(row)
        return if @payload.password_setup?
        raise Refused.new('no_account', 'the store has no account, and a request that sets up no password makes none') unless row&.account
        raise Refused.new('account_suspended', 'the account is suspended, and a request that sets up no password restores none') unless row.active?
      end

      # Nothing is created and nobody is added. A user of the account who has
      # never signed in gets a new link, since the answer that carried the
      # first one may have been lost; the new one replaces it. So does one who
      # is made safe now; a user who is not of the account is not touched, and
      # neither is anybody by a request that sets up no password.
      def existed(row, account)
        keep_user_limit(account)
        user = Claim.user_of(@payload.admin_email)
        member = user.present? && AccountUser.exists?(account_id: account.id, user_id: user.id)
        set_up = member && @payload.password_setup?
        claimed = claim(user) if set_up
        Result.new(row: row, account: account, outcome: 'existed', admin_is_member: member, claimed: claimed,
                   password_setup_url: (password_link(user) if set_up && (claimed || never_signed_in?(user))))
      end

      # The people of the earlier install may be gone, so the person named now
      # becomes an administrator next to whoever was there. A person who is not
      # a user of the account yet takes a place under its user limit: when the
      # account has none left, the request is refused as `user_limit_reached`
      # and the account stays suspended, as it was, with any erasure still
      # scheduled. Nobody is removed to make room; a user of the account, or
      # the store on a plan with room, can restore it and so withdraw the
      # erasure. The account is locked as Chatwoot's own check of a new user
      # locks it (AgentBuilder), so the two never fill the last place twice.
      def restore(row, account)
        account.lock!
        keep_user_limit(account)
        ensure_room_for_admin!(account)
        account.update!(status: :active)
        cancelled = Erasure.cancel!(row)
        row.update!(state: 'active')
        user, no_password, claimed = administrator
        membership = AccountUser.find_or_initialize_by(account_id: account.id, user_id: user.id)
        membership.update!(role: :administrator)
        Result.new(row: row, account: account, outcome: 'restored', admin_is_member: true, claimed: claimed, erasure_cancelled: cancelled,
                   password_setup_url: (password_link(user) if no_password || never_signed_in?(user)))
      end

      # The store's account was erased (or is being erased): a new one is made
      # into the store's row, as for a store that never had one. Nothing of the
      # erased account comes back.
      def recreate(row)
        user, no_password, claimed = administrator
        account = build_account(user)
        keep_user_limit(account)
        row.update!(account: account, state: 'active', erase_after: nil, erased_at: nil)
        StorefrontChat.create!(row, account)
        Result.new(row: row, account: account, outcome: 'created', admin_is_member: true, claimed: claimed,
                   password_setup_url: (password_link(user) if no_password))
      end

      # The limit the request states, when it states one; null removes it.
      def keep_user_limit(account)
        UserLimit.write!(account, @payload.user_limit) if @payload.user_limit_given?
      end

      def ensure_room_for_admin!(account)
        user = Claim.user_of(@payload.admin_email)
        return if user && AccountUser.exists?(account_id: account.id, user_id: user.id)
        return if UserLimit.room?(account)

        raise Refused.new('user_limit_reached', 'the account has as many users as its limit allows and the named person is not one of them')
      end

      # No session was ever given to them: the login page counts its sign-ins
      # (Devise's sign_in_count), and every session, the password page's
      # included, is a token of the user.
      def never_signed_in?(user)
        user.sign_in_count.to_i.zero? && user.tokens.blank?
      end

      # The user with that email, or a new confirmed one; whether no password
      # signs them in yet, so they get a link to set one; and what Claim did.
      # A new user gets a password nobody knows, as one made safe does; no
      # confirmation or invitation letter is sent. Nothing of a known and
      # confirmed user is touched.
      def administrator
        user = Claim.user_of(@payload.admin_email)
        if user
          claimed = claim(user)
          return [user, claimed.present?, claimed]
        end

        user = User.new(name: @payload.admin_name, email: @payload.admin_email, password: Claim.unusable_password)
        user.skip_confirmation!
        user.save!
        [user, true, nil]
      end

      def claim(user)
        Claim.new(user, name: @payload.admin_name).call
      end

      # Chatwoot's own account building, so a new account gets everything
      # Chatwoot and the overlay set up for one. The store's name, language and
      # time zone are used here and never afterwards.
      def build_account(user)
        current = Current.account
        _user, account = AccountBuilder.new(account_name: @payload.shop_name, email: user.email, user: user).perform
        account.locale = @payload.locale if Account.locales.key?(@payload.locale)
        account.custom_attributes = account.custom_attributes.merge('timezone' => @payload.timezone) if known_timezone?
        account.save! if account.changed?
        account
      ensure
        Current.account = current
      end

      def known_timezone?
        @payload.timezone.present? && TZInfo::Timezone.all_identifiers.include?(@payload.timezone)
      end

      # The helpdesk's own password page with a Devise reset token made now:
      # single use, and valid for the installation's `reset_password_within`.
      def password_link(user)
        token = user.send(:set_reset_password_token)
        "#{Provisioning.helpdesk_url}/app/auth/password/edit?#{{ reset_password_token: token }.to_query}"
      end
    end
  end
end
