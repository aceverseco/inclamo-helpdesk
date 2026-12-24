# frozen_string_literal: true

module Inclamo
  module Meta
    # The time several calls to Meta have together: a person waits for them
    # and the web server ends a request that takes too long.
    class Deadline
      def initialize(seconds)
        @ends_at = now + seconds
      end

      # Seconds for the next call. When none are left, Meta has not answered.
      def left
        seconds = @ends_at - now
        seconds.positive? ? seconds : raise(Error, Error::UNAVAILABLE)
      end

      private

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
