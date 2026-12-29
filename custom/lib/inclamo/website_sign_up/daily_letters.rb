# frozen_string_literal: true

module Inclamo
  module WebsiteSignUp
    # How many letters people may ask for on the sign-up page in a day (UTC), for
    # the whole installation. LetterLimit counts one mailbox and Limits one
    # network; whoever has many of both would still make this helpdesk write to
    # thousands of strangers, and lose it the good name with mail services that
    # all of its other letters need.
    #
    # A request takes its place before its letter goes, so nobody is told that a
    # letter is on its way when there is none left. Redis counts under the day.
    module DailyLetters
      VARIABLE = 'INCLAMO_SIGNUP_DAILY_LETTERS'
      # Twice the accounts of a day (DailyLimit): one of two letters may be a
      # second one, or go to somebody who has an account.
      DEFAULT = 100
      TAKEN = 'INCLAMO_SIGN_UP_DAY_LETTERS::%<day>s'

      module_function

      # Whether one more letter may be asked for today; it is then counted. A
      # request that is refused is not, so a number the operator raises is of use
      # the same day.
      def room?
        key = format(TAKEN, day: Time.now.utc.to_date.iso8601)
        return false if ::Redis::Alfred.get(key).to_i >= limit

        taken = ::Redis::Alfred.incr(key)
        ::Redis::Alfred.expire(key, 1.day.to_i)
        taken <= limit
      end

      # Tells the operator, once for each day whose letters are asked for.
      def alarm
        OperatorAlarm.raise_once('website_sign_up_letters_day', "Website sign-up on #{URI.parse(Provisioning.helpdesk_url).host}: #{limit} letters " \
                                                                'were asked for today (UTC), and nobody else can sign up by e-mail until ' \
                                                                "tomorrow. #{VARIABLE} is the number.",
                                 every: OperatorAlarm.rest_of_the_day)
      end

      def limit
        WebsiteSignUp.limit(VARIABLE, DEFAULT)
      end
    end
  end
end
