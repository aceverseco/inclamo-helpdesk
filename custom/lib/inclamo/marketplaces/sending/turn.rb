# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Sending
      # Whose turn it is in a dialog: one reply leaves at a time, and nobody
      # decides about an earlier one meanwhile (Settle). It keeps the order of
      # the replies. That nothing leaves twice does not rest on it, but on the
      # keys (Parts#begin!): a turn ends by itself when its holder was killed.
      class Turn
        LASTS = 90 # seconds

        # Yields the turn and answers true, or false while somebody has it.
        def self.take(thread_id)
          turn = new(thread_id)
          return false unless turn.begin!

          begin
            yield turn
          ensure
            turn.give_back
          end
          true
        end

        def initialize(thread_id)
          @key = "inclamo:marketplace:send:#{thread_id}"
          @owner = SecureRandom.hex(8)
        end

        def begin!
          ::Redis::Alfred.set(@key, @owner, nx: true, ex: LASTS)
        end

        # Before each step that asks the platform.
        def go_on!
          ::Redis::Alfred.expire(@key, LASTS) if ::Redis::Alfred.get(@key) == @owner
        end

        def give_back
          ::Redis::Alfred.delete_if_equals(@key, @owner)
        end
      end
    end
  end
end
