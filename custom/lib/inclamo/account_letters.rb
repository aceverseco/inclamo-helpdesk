# frozen_string_literal: true

module Inclamo
  # How many letters one account may have sent with the installation's sender in
  # a day (UTC), on an installation that works with a store app. Whoever makes
  # an account for a website on their own (WebsiteAccount) could otherwise have
  # their own words sent to anybody, and lose the sender the good name with mail
  # services that every account's letters need.
  #
  # Chatwoot counts these letters itself (AccountEmailRateLimitable), most of them
  # when they are queued, and stops them on its own cloud only; Custom::Account
  # makes its limit hold here. The modules beside this one count the rest:
  #
  #   Receivers        every letter of the account's mailers, for each address it
  #                    goes to, at the moment it goes;
  #   Answers          leaves it to Receivers whether an answer from a chat may go;
  #   Confirmations    the letters that ask somebody to confirm an address.
  #
  # Kinds counts them by their kind; VisitorTranscripts gives the transcripts
  # that visitors ask for a small number of their own, and OneNetwork whatever one
  # visitor causes; and Sender says whose
  # address the letters of a website's account carry. An invitation is counted
  # where it is asked for (AgentBuilder, Inclamo::Invitation). ConfirmedPeople
  # keeps the notices to an account's own people from those who never confirmed
  # their address.
  #
  # Not counted: a new password for somebody who confirmed their address and the
  # file of an export, each of which goes to whoever asked for it; the letters of
  # the sign-up (WebsiteSignUp::DailyLetters) and of the in-product support
  # (Support::Recipients), each with limits of its own; and whatever an inbox
  # sends by a mail server of its own.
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
    # Answers to visitors cannot take the last fifth of the day's letters, which
    # invitations, new addresses and notices need, and all other letters together
    # cannot take it either, for the answers need it as well.
    PARTS = 5

    module_function

    # The account's letters of a day, or nil when they are not limited. A
    # suspended account that has a number has no letter.
    def limit(account)
      return unless Provisioning.enabled?

      number = own(account) || of_all(account)
      number && account.suspended? ? 0 : number
    end

    # What answers to visitors may take of the day's number, and as many all
    # other letters.
    def part(number)
      number - (number / PARTS)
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
    private_class_method :own, :of_all
  end
end
