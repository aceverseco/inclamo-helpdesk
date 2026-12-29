# frozen_string_literal: true

module Inclamo
  # What the store app is told of the accounts that belong to a website and not
  # to a Shopify store (capability website-account-notice, contract in
  # docs/app-website-account.md): that one is active, suspended or erased, and
  # its site's address. The app then holds the same accounts in the same
  # states, and answers how many users each may have.
  #
  # Nothing in the helpdesk waits for it, and nothing calls it: once a minute a
  # job looks which accounts the app does not know as they are (Run) and tells
  # it of each (Telling). What it was told is in WebsiteAccountNotice, what an
  # answer means in Reading, and what a person has to look at goes to the
  # operator's chat (Alarms) and to a command (Status).
  module WebsiteAccountNotices
    # Every minute.
    CHECK_CRON = '* * * * *'

    class << self
      # The store app's address on this installation, which the accounts'
      # addresses are under; nil when it is not set or does not read.
      def app_address
        Provisioning::AgentServices.normalize(ENV.fetch(Shopify::AppKey::ADDRESS_VARIABLE, nil))
      end

      # The names of the settings without which the app is told nothing.
      def missing_settings
        [
          (Shopify::AppKey::ADDRESS_VARIABLE unless app_address),
          ('INCLAMO_APP_PROVISIONING_SECRET' unless Provisioning.enabled?)
        ].compact
      end

      # When the job comes: every minute, or in the end-to-end stack every few
      # seconds (a cron line of Inclamo::Sla's form).
      def check_cron
        seconds = Integer(ENV.fetch('INCLAMO_WEBSITE_ACCOUNT_NOTICE_SECONDS', ''), 10, exception: false) if ENV['INCLAMO_E2E'] == '1'
        seconds&.positive? ? Inclamo::Sla.check_cron(seconds) : CHECK_CRON
      end

      # The site's origin and the digest it is compared by, of the account's
      # oldest website inbox. The origin is nil for an address that is not
      # HTTPS, and for an account that has no such inbox or is gone.
      def site_of(account)
        inbox = account&.inboxes&.where(channel_type: 'Channel::WebWidget')&.order(:id)&.first
        address = inbox&.channel&.website_url
        [Provisioning::StorefrontAddress.origin(address), WebsiteAccountNotice.digest_of(address)]
      end
    end
  end
end
