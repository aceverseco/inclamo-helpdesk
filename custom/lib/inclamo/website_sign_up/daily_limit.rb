# frozen_string_literal: true

module Inclamo
  module WebsiteSignUp
    # How many accounts people make on their own in a day (UTC), for the whole
    # installation: a brake, so a flood of sign-ups is noticed before it costs.
    # Counted from the record of website accounts (WebsiteAccount), where those
    # of the operator's command do not count.
    module DailyLimit
      VARIABLE = 'INCLAMO_SIGNUP_DAILY_LIMIT'
      DEFAULT = 50
      LOCK = Digest::SHA256.hexdigest('inclamo-website-sign-up:day').first(15).to_i(16)

      module_function

      # Whether today's accounts are made. For the transaction that is about to
      # make one: the lock is held until it ends, so of two at the last place the
      # second waits and then counts the account of the first.
      def reached?
        ApplicationRecord.connection.execute("SELECT pg_advisory_xact_lock(#{LOCK})")
        full?
      end

      # The same without the lock, for whoever is about to make nothing.
      def full?
        ApplicationRecord.uncached { made_today } >= limit
      end

      # Tells the operator, once for each day whose number is reached. Outside
      # any transaction: it waits for the chat's answer.
      def alarm
        OperatorAlarm.raise_once('website_sign_up_day', "Website sign-up on #{URI.parse(Provisioning.helpdesk_url).host}: #{limit} accounts were " \
                                                        "made today (UTC), and nobody else can sign up until tomorrow. #{VARIABLE} is the number.",
                                 every: OperatorAlarm.rest_of_the_day)
      end

      def made_today
        WebsiteAccount.where.not(made_via: 'operator').where(created_at: Time.now.utc.beginning_of_day..).count
      end

      def limit
        WebsiteSignUp.limit(VARIABLE, DEFAULT)
      end
      private_class_method :made_today, :limit
    end
  end
end
