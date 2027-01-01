# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # Prepended to the mailers of the notices to an account's own people, its
    # administrators, a team or one agent (custom/config/overlay.rb): on an
    # installation that works with a store app such a letter goes to people of the
    # account who confirmed their address, and to nobody while none has. Whoever is
    # in the account said yes to that, and they are few, so no notice is a letter of
    # the account's day. The people of a suspended account that has a number get
    # none.
    module ConfirmedPeople
      # Goes to whoever asked for it.
      EXPORT = 'contact_export_complete'

      def mail(headers = {}, &)
        return super unless Provisioning.enabled?

        people = Array(headers[:to]) & inclamo_confirmed_people
        super(headers.merge(to: people), &) if people.any?
      end

      private

      def inclamo_confirmed_people
        account = @conversation&.account || Current.account
        return [] if account.suspended? && AccountLetters.limit(account) && action_name != EXPORT

        account.users.where.not(confirmed_at: nil).pluck(:email)
      end
    end
  end
end
