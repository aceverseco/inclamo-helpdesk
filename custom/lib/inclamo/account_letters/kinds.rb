# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # What the letters of an account were today (UTC): `answers`, `transcripts`,
    # and `invitations` with the other letters to an address somebody entered: those
    # that ask to confirm it and the instructions for a help center's domain. They
    # are counted together with the number of all (Custom::Account), which has a part
    # that answers cannot take and one for answers only, and the line that tells the
    # operator that it is reached names them (AlarmJob). `for_visitors` counts the
    # transcripts that visitors asked for (VisitorTranscripts).
    module Kinds
      KEY = 'INCLAMO_ACCOUNT_LETTERS::%<account_id>d::%<day>s'

      module_function

      # How many of the kind there are with these. Within a transaction of
      # Redis's that is known once it is made.
      def count(account_id, kind, number, redis = nil)
        return ::Redis::Alfred.with { |one| count(account_id, kind, number, one) } unless redis

        counted = redis.hincrby(key(account_id), kind, number)
        redis.expire(key(account_id), 1.day.to_i)
        counted
      end

      def today(account_id)
        counted = ::Redis::Alfred.with { |redis| redis.hgetall(key(account_id)) }
        Hash.new(0).merge(counted.transform_values(&:to_i))
      end

      def key(account_id)
        format(KEY, account_id: account_id, day: Time.zone.today)
      end
    end
  end
end
