# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # What the letters of an account were today (UTC), for the line that tells the
    # operator that its number is reached (AlarmJob): `answers`, `transcripts`,
    # `invitations` with the letters that ask to confirm an address, and
    # `notices`, which are all the others. `for_visitors` counts the transcripts
    # that visitors asked for (VisitorTranscripts).
    module Kinds
      KEY = 'INCLAMO_ACCOUNT_LETTERS::%<account_id>d::%<day>s'

      module_function

      # How many of the kind there are with these.
      def count(account_id, kind, number)
        ::Redis::Alfred.with do |redis|
          redis.hincrby(key(account_id), kind, number).tap { redis.expire(key(account_id), 1.day.to_i) }
        end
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
