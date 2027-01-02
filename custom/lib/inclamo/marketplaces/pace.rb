# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # When a shop is read again (capability marketplace-inbound): how often its
    # lists are asked for, and how long to wait after a failure. Times are
    # spread a little, so that shops do not ask all at once.
    #
    # Two settings make things happen sooner, and only in the end-to-end
    # environment (INCLAMO_E2E=1): INCLAMO_MARKETPLACE_POLL_SECONDS is the
    # interval of every list, INCLAMO_MARKETPLACE_WAIT_SECONDS the longest wait
    # of our own. A time a platform names is never shortened.
    module Pace
      # The longest wait of our own before something is tried again.
      LONGEST = 15.minutes.to_i
      # Waits before a dialog that failed is read again; the last one stays.
      DIALOG_WAITS = [1.minute, 5.minutes, 15.minutes].map(&:to_i).freeze
      DISPATCH_SECONDS = 30
      JITTER = 0.1
      # Whatever waits for the next minute does not all come in its first second.
      NEXT_MINUTE_SPREAD = 20

      class << self
        # `feed` is the adapter's Feed throughout.
        def poll_again_at(feed)
          interval(feed).then { |seconds| Time.current + (seconds * rand((1 - JITTER)..(1 + JITTER))) }
        end

        # Of a list that begins at many shops at the same moment: at any time of its
        # first interval. From then on they stay apart.
        def first_turn(feed)
          Time.current + (interval(feed) * rand(0.0..1.0))
        end

        # The turn after the one that is handed out now. A list that keeps
        # failing keeps its longer wait until a reading has gone well.
        def next_turn(feed, row)
          row.failures.zero? ? poll_again_at(feed) : after_failures(feed, row.failures)
        end

        # After so many failures in a row: twice the interval, then twice that.
        def after_failures(feed, failures)
          wait = own([interval(feed) * (2**[failures, 20].min), LONGEST].min)
          Time.current + [wait * rand((1 - JITTER)..1), interval(feed)].max
        end

        # A right that is missing: the seller may open it at any moment, and
        # asking more often would not help.
        def after_missing_right
          Time.current + (own(LONGEST) * rand((1 - JITTER)..1))
        end

        def read_again_at(failures)
          Time.current + own(DIALOG_WAITS[failures - 1] || DIALOG_WAITS.last)
        end

        # When to go on after a Throttled: at the time the platform named, or a
        # little later, and in the next minute where nobody named one. The calls
        # of a minute come back at once for every shop, those of a method for each
        # at its own time.
        def after_throttled(error)
          named = error.retry_after unless error.instance_of?(Error::OverBudget)
          return Time.current + [named * rand(1.0..(1 + JITTER)), 1].max if named

          Time.current.beginning_of_minute + 1.minute + rand(0.0..NEXT_MINUTE_SPREAD)
        end

        # How often feeds that are due are handed out.
        def dispatch_seconds
          Inclamo::Sla.even_interval([setting('POLL') || DISPATCH_SECONDS, DISPATCH_SECONDS].min)
        end

        def dispatch_cron
          Inclamo::Sla.check_cron(dispatch_seconds)
        end

        # A wait of our own in seconds, no longer than the tests allow.
        def own(seconds)
          [seconds.to_i, setting('WAIT')].compact.min
        end

        private

        def interval(feed)
          setting('POLL') || feed.seconds
        end

        def setting(name)
          return unless ENV['INCLAMO_E2E'] == '1'

          value = Integer(ENV.fetch("INCLAMO_MARKETPLACE_#{name}_SECONDS", ''), 10, exception: false)
          value if value&.positive?
        end
      end
    end
  end
end
