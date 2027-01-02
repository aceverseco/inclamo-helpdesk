# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # What a platform is asked of one shop, method by method, for a platform that
    # limits each of its methods on its own. The count of all calls to a platform
    # from one address says nothing of these: one method may be used up while the
    # sum is still low.
    #
    # Of what the platform documents four fifths are used, in any sixty seconds
    # and not in a minute of the clock: where the platform's own minute begins is
    # not known. And of those a reading leaves a fifth to a reply, which looks at
    # the dialog as well.
    class MethodBudget
      SHARE = Rational(4, 5)
      READING_SHARE = Rational(4, 5)
      WINDOW = 60 # seconds
      KEYS = 'inclamo:marketplace:method'

      def initialize(connection, purpose)
        @connection = connection
        @reading = Budget::SHARES.key?(purpose)
      end

      # Counts one call of `method`, of which the platform takes `documented` a
      # minute, or raises MethodOverBudget: then it must not be made. A shop that is
      # being connected has no row yet and is asked once.
      def spend!(method, documented)
        return unless @connection.id

        key = "#{KEYS}:#{@connection.id}:#{method}"
        now = Time.current.to_f
        call = "#{now}:#{SecureRandom.hex(4)}"
        calls, oldest = count(key, call, now)
        return if calls <= allowed(documented)

        ::Redis::Alfred.with { |redis| redis.zrem(key, call) }
        wait = (oldest + WINDOW - now).ceil.clamp(1, WINDOW)
        raise Error::MethodOverBudget.new("the calls of #{method} for this shop are used up", retry_after: wait)
      end

      private

      def allowed(documented)
        (documented * SHARE * (@reading ? READING_SHARE : 1)).floor
      end

      # [the calls of the last sixty seconds with this one, the time of the first].
      def count(key, call, now)
        ::Redis::Alfred.with do |redis|
          _, _, calls, first, = redis.multi do |all|
            all.zremrangebyscore(key, '-inf', now - WINDOW)
            all.zadd(key, now, call)
            all.zcard(key)
            all.zrange(key, 0, 0, with_scores: true)
            all.expire(key, WINDOW * 2)
          end
          [calls, first.first.last]
        end
      end
    end
  end
end
