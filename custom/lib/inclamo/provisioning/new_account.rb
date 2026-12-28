# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The person and the account of a new account of a hosted helpdesk, made
    # the same way for a store (Provision) and for a website
    # (WebsiteAccountForProvedEmail). Both know that the email is the person's,
    # and call this inside a transaction of their own, so that a new account is
    # there with everything it starts with or not at all.
    module NewAccount
      module_function

      # The user with that email, or a new confirmed one; whether no password
      # signs them in yet, so they get a link to set one; and what Claim did.
      # A new user gets a password nobody knows, as one made safe does; no
      # confirmation or invitation letter is sent. Nothing of a known and
      # confirmed user is touched.
      def administrator(email:, name:)
        user = Claim.user_of(email)
        if user
          claimed = Claim.new(user, name: name).call
          return [user, claimed.present?, claimed]
        end

        user = User.new(name: name, email: email, password: Claim.unusable_password)
        user.skip_confirmation!
        user.save!
        [user, true, nil]
      end

      # Chatwoot's own account building, so a new account gets everything
      # Chatwoot and the overlay set up for one. A language Chatwoot does not
      # have and an unknown time zone are left out.
      def build(user, name:, locale:, timezone: nil)
        current = Current.account
        _user, account = AccountBuilder.new(account_name: name, email: user.email, user: user).perform
        account.locale = locale if Account.locales.key?(locale)
        account.custom_attributes = account.custom_attributes.merge('timezone' => timezone) if known_timezone?(timezone)
        account.save! if account.changed?
        account
      ensure
        Current.account = current
      end

      def known_timezone?(timezone)
        timezone.present? && TZInfo::Timezone.all_identifiers.include?(timezone)
      end
    end
  end
end
