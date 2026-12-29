# frozen_string_literal: true

module Inclamo
  # How many letters one account may have sent with the installation's sender in
  # a day (UTC), on an installation that works with a store app. Whoever makes
  # an account for a website on their own (WebsiteAccount) could otherwise have
  # their own words sent to anybody, and lose the sender the good name with mail
  # services that every account's letters need.
  #
  # Chatwoot counts these letters itself (AccountEmailRateLimitable) and stops
  # them on its own cloud only; Custom::Account makes its limit hold here. What
  # Chatwoot sends without asking is asked for by the modules beside this one:
  # Receivers, Confirmations and RuleNotices, and by
  # Custom::Api::V1::Accounts::PortalsController.
  #
  # Not counted, for a stranger chooses neither the words nor the receiver: a
  # new password for somebody who confirmed their address, the notices about
  # imports, exports, channels and integrations, the letters of the sign-up
  # (WebsiteSignUp::DailyLetters) and of the in-product support, each with limits
  # of its own; and whatever an inbox sends by a mail server of its own.
  module AccountLetters
    # The account's own number in its `limits`, as Chatwoot names it.
    KEY = 'emails'
    # Of every account that belongs to a website.
    WEBSITE_VARIABLE = 'INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS'
    WEBSITE_DEFAULT = 50
    # Of every other account: none has a number until the operator sets it.
    # Chatwoot's ACCOUNT_EMAILS_LIMIT is no such setting: every installation has
    # it from the start, with a number nobody chose.
    VARIABLE = 'INCLAMO_ACCOUNT_DAILY_LETTERS'

    module_function

    # The account's letters of a day, or nil when they are not limited. A
    # suspended account that has a number has no letter.
    def limit(account)
      return unless Provisioning.enabled?

      number = own(account) || of_all(account)
      number && account.suspended? ? 0 : number
    end

    # For Chatwoot's log line about the day's letters: tells the operator too,
    # unless they know the account already. By a job, since an invitation is
    # refused inside a transaction, which would wait for the chat's answer.
    def alarm(account)
      AlarmJob.perform_later(account.id, limit(account)) unless account.suspended?
    end

    def own(account)
      number = Integer(UserLimit.limits_of(account)[KEY].to_s, 10, exception: false)
      number unless number&.negative?
    end

    def of_all(account)
      return WebsiteSignUp.limit(WEBSITE_VARIABLE, WEBSITE_DEFAULT) if of_a_website?(account)

      WebsiteSignUp.limit(VARIABLE, nil)
    end

    # The table is asked for first: a new image may run before its migrations,
    # and the letters of stores go on then.
    def of_a_website?(account)
      WebsiteAccount.connection.table_exists?(WebsiteAccount.table_name) && WebsiteAccount.account?(account)
    end
    private_class_method :own, :of_all, :of_a_website?
  end
end
