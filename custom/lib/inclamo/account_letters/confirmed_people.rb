# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # Prepended to the mailers that write to an account's administrators or to a
    # team (custom/config/overlay.rb): on an installation that works with a store
    # app such a letter goes to the people who confirmed their address, as
    # Chatwoot's own notices to one agent do, and to nobody while none has.
    module ConfirmedPeople
      def mail(headers = {}, &)
        return super unless Provisioning.enabled?

        account = @conversation&.account || Current.account
        people = Array(headers[:to]) - account.users.where(confirmed_at: nil).pluck(:email)
        super(headers.merge(to: people), &) if people.any?
      end
    end
  end
end
