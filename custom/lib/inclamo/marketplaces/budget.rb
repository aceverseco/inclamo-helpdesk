# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # What the platforms are asked at all: every call of an adapter goes past
    # here before it leaves (Adapter#request). Three things hold a call back,
    # and none of them reaches the platform:
    #
    # - The platform shut our address out: nothing is asked of it from this
    #   address until that is over, for any shop.
    # - It asked a shop to slow down: the shop is not read before the time it
    #   named. A reply may still try, and the platform has the last word on it.
    # - The minute is used up. The calls to a platform are counted per minute
    #   and address, for all shops together, up to the adapter's
    #   `requests_per_minute`. Reading may use four fifths of it; the rest is
    #   kept for replies and for connecting a shop, so no reading keeps a
    #   person waiting.
    #
    # Workers behind another address say so with a name of their own in
    # INCLAMO_MARKETPLACE_EGRESS.
    class Budget
      READING_SHARE = Rational(4, 5)
      # Where the platform does not say for how long it shut us out.
      BLOCKED_FOR = 30.minutes.to_i
      KEYS = 'inclamo:marketplace'

      def self.address
        ENV.fetch('INCLAMO_MARKETPLACE_EGRESS', '').strip.presence || 'default'
      end

      def initialize(platform, connection, purpose)
        @platform = platform
        @connection = connection
        @reading = purpose == :poll
      end

      # Counts one call, or raises Throttled: then it must not be made.
      def spend!
        hold(blocked_key, Error::EgressBlocked, 'has shut this address out')
        hold(slow_key, Error::Throttled, 'asked this shop to slow down') if @reading && slow_key

        over! if spent >= limit
        return if count(+1) <= limit

        # Somebody took the last one meanwhile.
        count(-1)
        over!
      end

      # Remembers for how long the platform wants no calls. Answers the error.
      def heed(error)
        case error
        when Error::OverBudget then nil
        when Error::EgressBlocked then keep_until(blocked_key, error.retry_after || Pace.own(BLOCKED_FOR))
        when Error::Throttled then keep_until(slow_key, error.retry_after) if slow_key && error.retry_after
        end
        error
      end

      private

      def limit
        cap = @platform.requests_per_minute
        @reading ? (cap * READING_SHARE).floor : cap
      end

      def blocked_key
        "#{KEYS}:blocked:#{@platform.key}:#{self.class.address}"
      end

      # A shop that is being connected has no row yet.
      def slow_key
        "#{KEYS}:slow:#{@connection.id}" if @connection.id
      end

      def minute_key
        "#{KEYS}:calls:#{@platform.key}:#{self.class.address}:#{Time.current.to_i / 60}"
      end

      def spent
        ::Redis::Alfred.get(minute_key).to_i
      end

      def count(by)
        ::Redis::Alfred.with do |redis|
          redis.multi do |both|
            both.incrby(minute_key, by)
            both.expire(minute_key, 2.minutes.to_i)
          end.first
        end
      end

      def over!
        raise Error::OverBudget.new("the calls to #{@platform.key} of this minute are used up", retry_after: 60 - (Time.current.to_i % 60))
      end

      def hold(key, error, words)
        left = ::Redis::Alfred.get(key).to_f - Time.current.to_f
        raise error.new("#{@platform.key} #{words}", retry_after: left.ceil) if left.positive?
      end

      # An earlier word that lasts longer stays, also when two come at once.
      def keep_until(key, seconds)
        seconds = [seconds, 1].max
        ends = Time.current.to_f + seconds
        ::Redis::Alfred.with do |redis|
          kept = nil
          until kept
            kept = redis.watch(key) do
              next redis.unwatch if redis.get(key).to_f >= ends

              redis.multi { |all| all.set(key, ends, ex: seconds.ceil) }
            end
          end
        end
      end
    end
  end
end
