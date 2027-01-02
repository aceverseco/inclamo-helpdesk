# frozen_string_literal: true

module Inclamo
  # What the store app is told of the accounts that belong to a website and not
  # to a Shopify store (capability website-account-notice, contract in
  # docs/app-website-account.md): that one is active, suspended or erased, its
  # site's address, and of an active one the articles its AI agent answers from
  # (AgentArticles) and the wish to have its site moved into them (SiteMove). The
  # app then holds the same accounts in the same states, and answers how many users
  # each may have.
  #
  # Nothing in the helpdesk waits for it, and nothing calls it: once a minute a
  # job looks which accounts the app does not know as they are (Run) and tells
  # it of each (Telling). What it was told is in WebsiteAccountNotice, how a
  # site's address is read in SiteAddress, what an answer means in Reading, and
  # what a person has to look at goes to the operator's chat (Alarms) and to a
  # command (Status). Another command has the app told of all of them again
  # (tell_again), and after a restore from a backup one that does more
  # (AfterRestore).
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

      # Has the app told of every website account again by the next runs, with all
      # that belongs to it, whatever it confirmed, refused or stopped for. Answers
      # the line for the operator's screen.
      def tell_again
        WebsiteAccountNotice.make_missing
        accounts = WebsiteAccountNotice.tell_all_again
        "#{accounts} website #{'account'.pluralize(accounts)} #{accounts == 1 ? 'is' : 'are'} told to the store app again, from the next minute on."
      end

      # When the job comes: every minute, or in the end-to-end stack every few
      # seconds (a cron line of Inclamo::Sla's form).
      def check_cron
        seconds = Integer(ENV.fetch('INCLAMO_WEBSITE_ACCOUNT_NOTICE_SECONDS', ''), 10, exception: false) if ENV['INCLAMO_E2E'] == '1'
        seconds&.positive? ? Inclamo::Sla.check_cron(seconds) : CHECK_CRON
      end
    end
  end
end
