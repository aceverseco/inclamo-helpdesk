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
    #   person waiting. The pages of public lists stop at half of what reading
    #   may use, so that calls are left for the chats of every shop. A platform
    #   that names none, but limits each of its methods, has the MethodBudget in
    #   place of this.
    #
    # Workers behind another address say so with a name of their own in
    # INCLAMO_MARKETPLACE_EGRESS.
    class Budget
      # Up to which part of the minute's calls each kind of reading may go on.
      SHARES = { poll: Rational(4, 5), public: Rational(2, 5) }.freeze
      # Where the platform does not say for how long it shut us out.
      BLOCKED_FOR = 30.minutes.to_i
      KEYS = 'inclamo:marketplace'

      def self.address
        ENV.fetch('INCLAMO_MARKETPLACE_EGRESS', '').strip.presence || 'default'
      end

      # Until when a platform takes nothing from an address of ours, for people:
      # in whole minutes, or nil. Whoever asks need not be behind that address.
      def self.shut_out_until(platform)
        ends = ::Redis::Alfred.get(shut_out_key(platform)).to_f
        whole_minute(Time.at(ends).utc) if ends > Time.current.to_f
      end

      # A time that is told to somebody has passed when he reads it on a clock.
      def self.whole_minute(time)
        Time.at((time.to_f / 60).ceil * 60).utc
      end

      def self.shut_out_key(platform)
        "#{KEYS}:shut_out:#{platform}"
      end

      def initialize(platform, connection, purpose)
        @platform = platform
        @connection = connection
        @share = SHARES[purpose]
      end

      # Counts one call, or raises Throttled: then it must not be made.
      def spend!
        hold(blocked_key, Error::EgressBlocked, 'has shut this address out')
        hold(slow_key, Error::Throttled, 'asked this shop to slow down') if @share && slow_key
        return unless @platform.requests_per_minute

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
        when Error::EgressBlocked
          [blocked_key, self.class.shut_out_key(@platform.key)].each { |key| keep_until(key, error.retry_after || Pace.own(BLOCKED_FOR)) }
        when Error::Throttled then keep_until(slow_key, error.retry_after) if slow_key && error.retry_after
        end
        error
      end

      private

      def limit
        cap = @platform.requests_per_minute
        @share ? (cap * @share).floor : cap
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
