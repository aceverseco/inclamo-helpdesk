# frozen_string_literal: true

module Inclamo
  module Provisioning
    # Hands a user whose email was never confirmed to the person whose email it
    # is. Anybody can register an email that is not theirs, so nothing such a
    # user holds is known to be the person's: whoever made it may have the
    # password, a session, an API key, a phone that gets its notices, a second
    # factor or a letter that moves it to an email of their own. The caller has
    # the word of somebody who verified the email (the store app, for Shopify),
    # or proved it itself (WebsiteAccountForProvedEmail), and calls this before
    # it gives the user an account, an address or a link.
    #
    # Everything is replaced or removed, and the user is confirmed without a
    # letter: until now nobody opened one sent to that email, since both the
    # confirmation and the password letter confirm, so its owner loses nothing
    # they use. The user also leaves the accounts they never said yes to
    # (#leave_accounts).
    #
    # It is all done or none of it: in one transaction, the caller's when there
    # is one, so a caller that fails or refuses later leaves the user as they
    # were. A confirmed user is not touched, whatever they hold. A request of
    # the earlier holder that is still under way changes nothing of the user
    # after it (Guard) and shows nothing (AnswerGuard, KeyGuard, ChannelGuard).
    class Claim
      # What was done, for the record: never an email, a name or a key.
      Claimed = Struct.new(:user_id, :left_account_ids, keyword_init: true)

      # A random password that is kept nowhere: no password signs its user in
      # until they set one of their own.
      def self.unusable_password
        "#{SecureRandom.alphanumeric(48)}aA1!"
      end

      # The user with that email, their row locked until the caller's
      # transaction ends. Whoever is changing them at that moment, or moving
      # them to another email by a letter opened just now, is waited for: a
      # user who moved away is not found, and nobody deletes or moves the one
      # who is found before the caller is done.
      def self.user_of(email)
        User.lock.find_by(email: email&.downcase)
      end

      # Writes down what was done for `account_id`, once: an entry of the
      # provisioning record, with the store app's request when there was one,
      # and the accounts the user left, which the record has no place for, by
      # number in the log. Nothing for a nil `claimed`.
      def self.record(claimed, account_id:, shop_domain: nil, request_id: nil)
        return unless claimed

        ProvisioningEvent.record(outcome: 'user_claimed', shop_domain: shop_domain, request_id: request_id,
                                 account_id: account_id, user_id: claimed.user_id)
        Rails.logger.info("[inclamo provisioning] unconfirmed user #{claimed.user_id} made safe for account #{account_id}, " \
                          "accounts left: #{claimed.left_account_ids.join(', ').presence || 'none'}")
      end

      # `name` replaces the one the user has, when it is given. `account` is the
      # one the caller lets them into: a place they have there stays.
      def initialize(user, name: nil, account: nil)
        @user = user
        @name = name
        @account = account
      end

      # Claimed, or nil when the user is confirmed, also by another request
      # that came first and was waited for.
      def call
        return if @user.confirmed?

        @user.with_lock do
          next if @user.confirmed?

          left = leave_accounts
          replace_sign_in
          replace_keys
          Claimed.new(user_id: @user.id, left_account_ids: left)
        end
      end

      private

      # Out of every account somebody added them to, whom they never answered,
      # and out of every account that is no store's, such as the one a
      # registration makes for itself: whoever made it may still be in it.
      # Through Chatwoot's own removal, which takes them out of its inboxes,
      # teams and conversations. The account itself stays.
      def leave_accounts
        of_stores = ProvisionedAccount.where.not(account_id: nil).select(:account_id)
        theirs = AccountUser.joins(:account).where(user_id: @user.id).where.not(account_id: @account&.id)
        left = theirs.where.not(inviter_id: nil).or(theirs.where.not(account_id: of_stores))
        left.order(:account_id).map { |membership| membership.destroy!.account_id }
      end

      # The password, the sessions, the second factor and the letters. With the
      # password Chatwoot changes the key of live updates (Pubsubable), and with
      # the sessions the list of them (User#sync_user_sessions). Not validated:
      # an old user may not pass today's rules.
      def replace_sign_in
        @user.assign_attributes(password: Claim.unusable_password, tokens: {},
                                otp_required_for_login: false, otp_secret: nil, otp_backup_codes: nil, consumed_timestep: nil,
                                confirmation_token: nil, reset_password_token: nil, unconfirmed_email: nil)
        @user.name = @name if @name.present?
        @user.skip_confirmation!
        @user.save!(validate: false)
      end

      # The API key, and the browsers and phones that get the user's notices.
      def replace_keys
        @user.access_token ? @user.access_token.regenerate_token : @user.create_access_token
        @user.notification_subscriptions.destroy_all
      end
    end
  end
end
