# frozen_string_literal: true

module Inclamo
  module WebsiteSignUp
    # How many letters of the sign-up page one mailbox gets, whoever asks for
    # them and however its address is spelled (Provisioning::Mailbox): MAXIMUM
    # in PERIOD. Redis has a place for each, under the mailbox's digest, that is
    # free again when its time is over.
    module LetterLimit
      MAXIMUM = 3
      PERIOD = 1.hour
      PLACE = 'INCLAMO_SIGN_UP_LETTERS::%<mailbox>s::%<number>s'

      module_function

      # Whether the letter may go now. One that is tried again has its place
      # already, and holds it from this attempt on.
      def room?(email, name)
        mailbox = Provisioning::Mailbox.digest(email)
        places = (1..MAXIMUM).map { |number| format(PLACE, mailbox: mailbox, number: number) }
        own = places.find { |place| ::Redis::Alfred.get(place) == name }
        return ::Redis::Alfred.set(own, name, ex: PERIOD.to_i).present? if own

        places.any? { |place| ::Redis::Alfred.set(place, name, nx: true, ex: PERIOD.to_i) }
      end
    end
  end
end
