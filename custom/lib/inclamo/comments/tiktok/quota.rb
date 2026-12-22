# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # Keeps the calls inside TikTok's limits, which count per endpoint: 40 a
      # minute for one TikTok account, 600 a minute and 10 a second for the app
      # ("Rate limits", the basic level). Whoever passes them is refused for five
      # minutes, so a call beyond them is not made at all.
      #
      # The calls of the last minute are counted in Redis, for every process of the
      # installation, and one is counted before it is made. A caller waits for its
      # turn as long as it has patience: a person's action a moment, a reading of
      # the posts for minutes. A reading leaves a fifth of each limit to the events
      # and the actions of people.
      module Quota
        PER_ACCOUNT = 40
        PER_APP = 600
        PER_APP_A_SECOND = 10
        READERS_SHARE = 0.8
        # What TikTok asks for once a limit of a minute was passed.
        PAUSE = 5.minutes
        KEY = 'INCLAMO_TIKTOK_COMMENTS_QUOTA::%<endpoint>s::%<who>s'

        # KEYS[1] is the endpoint's pause, each further key a sorted set of the
        # calls in its window. ARGV: the time and an id of this call, then the
        # window and the limit of each set. Answers 0 when the call may be made,
        # counted in every set, or the milliseconds to wait, counted in none.
        COUNT = <<~LUA
          local paused = redis.call('PTTL', KEYS[1])
          if paused > 0 then return paused end
          local now = tonumber(ARGV[1])
          for i = 2, #KEYS do
            local window = tonumber(ARGV[2 * i - 1])
            redis.call('ZREMRANGEBYSCORE', KEYS[i], '-inf', now - window)
            if redis.call('ZCARD', KEYS[i]) >= tonumber(ARGV[2 * i]) then
              local oldest = redis.call('ZRANGE', KEYS[i], 0, 0, 'WITHSCORES')
              return math.max(1, tonumber(oldest[2]) + window - now)
            end
          end
          for i = 2, #KEYS do
            redis.call('ZADD', KEYS[i], now, ARGV[2])
            redis.call('PEXPIRE', KEYS[i], ARGV[2 * i - 1])
          end
          return 0
        LUA

        module_function

        # Counts one call, or raises Throttled, and then nothing was sent.
        # `until_time`: how long the caller may wait; `reading`: see above.
        def take(endpoint, account_id:, until_time:, reading: false)
          loop do
            wait = count(endpoint, account_id, reading) / 1000.0
            return if wait.zero?
            raise Error::Throttled, 'the calls TikTok takes now are used up' if Time.current + wait > until_time

            sleep(wait)
          end
        end

        # TikTok said that a limit was passed: nobody calls the endpoint for a while.
        def pause!(endpoint)
          ::Redis::Alfred.set(key(endpoint, 'pause'), '1', ex: PAUSE.to_i)
        end

        def count(endpoint, account_id, reading)
          share = reading ? READERS_SHARE : 1
          limits = [["account:#{account_id}", 60_000, PER_ACCOUNT], ['app:minute', 60_000, PER_APP], ['app:second', 1_000, PER_APP_A_SECOND]]
          keys = limits.map { |who, _window, _limit| key(endpoint, who) }
          numbers = limits.flat_map { |_who, window, limit| [window, (limit * share).to_i] }
          now = (Time.current.to_f * 1000).to_i
          ::Redis::Alfred.with { |redis| redis.eval(COUNT, keys: [key(endpoint, 'pause'), *keys], argv: [now, SecureRandom.uuid, *numbers]) }
        end

        def key(endpoint, who)
          format(KEY, endpoint: endpoint, who: who)
        end
        private_class_method :count, :key
      end
    end
  end
end
