# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Monomarket
        # Where the reading of the list stands, kept as its cursor. The list has
        # no "since", so a reading goes through all open requests and then finds
        # out what became of those that are missing now:
        #
        #   :open     a page of the open requests;
        #   :missing  one request that was open at the last reading and is not
        #             among them now;
        #   :closed   a page of the closed requests, at every fifth reading, back
        #             to where the last such look began: one that was opened and
        #             closed between two readings is only there.
        #
        # Each step is one call and is kept before the next, so nothing is asked
        # for twice when a reading stops in the middle. After LASTS it begins
        # anew: the pages have moved on by then. A request leaves `open` only once
        # it is known what became of it, and those a broken reading saw come into
        # it: so whatever that one did not get to, or a page that moved left out, is
        # found by the next one.
        class Place
          LASTS = 2.minutes
          CLOSED_EVERY = 5
          # How far monomarket's clock may be behind ours.
          CLOCKS = 5.minutes
          # A request without a last message has to be read to learn whether there
          # is a new one. Fewer of them in one reading than monomarket lets us read
          # in a minute (38), so that each has its turn. Where it is slow, a reading
          # ends before the last of them, and the next one begins with those.
          BLIND_AT_ONCE = 30

          # `after` is monomarket's own cursor of the next page.
          attr_reader :after

          def initialize(cursor)
            kept = parse(cursor)
            @readings = @reading = kept['readings'].to_i
            @open = Array(kept['open'])
            @seen = Array(kept['seen'])
            @idle, @blind, @blind_now, @began, @looked = kept.values_at('idle', 'blind', 'blind_now', 'began', 'looked').map(&:to_i)
            @after, @missing = kept.values_at('after', 'missing')
            begin_anew unless kept['at'].to_i > LASTS.ago.to_i
          end

          def step
            return :open if @missing.nil?
            return :missing if @missing.any?

            :closed
          end

          def done?
            @done.present?
          end

          # Whether no reading has come to its end yet: what is there now was there
          # before the shop was connected, as far as nothing says otherwise.
          def first?
            @reading.zero?
          end

          # The reading at which it was this request's turn to be read without a sign
          # of a new message: this one, or one of the last two where there are more
          # than BLIND_AT_ONCE of them, and so on. Below zero for one whose turn has
          # not come yet.
          def turn(id)
            rounds = ([@blind, @blind_now].max / BLIND_AT_ONCE.to_f).ceil
            @reading - ((@reading + Zlib.crc32(id)) % [rounds, 1].max)
          end

          # A page of open requests was read, `blind` of them without a last
          # message; `after` is the cursor behind it.
          def saw(ids, after, blind: 0)
            @blind_now += blind
            turn_page(ids, after)
            return if @after

            @blind = @blind_now
            @missing = @open - @seen
            @open |= @seen
            finish unless @missing.any? || closed_due?
          end

          def next_missing
            @missing.first
          end

          # What became of the first of the missing: whether it is still to be
          # looked for in the list of open ones.
          def settle(open:)
            id = @missing.shift
            @open.delete(id) unless open
            finish unless @missing.any? || closed_due?
          end

          # A page of closed requests was read, the newest first, down to `earliest`
          # (a time, or nil). Where that is before the last look began, or before
          # `started_at`, nothing new comes behind it.
          def saw_closed(ids, after, earliest, started_at)
            from = [Time.at(@looked).utc - CLOCKS, started_at].max
            turn_page(ids, (after if earliest && earliest >= from))
            return if @after

            @looked = @began
            finish
          end

          def to_s
            kept = { readings: @readings, open: @open, blind: @blind, looked: @looked }
            kept.merge!({ at: Time.current.to_i, began: @began, blind_now: @blind_now, missing: @missing }.compact) unless done?
            kept.merge!({ after: @after, seen: @seen, idle: @idle }) if @after
            kept.to_json
          end

          private

          def begin_anew
            # Behind the open ones `seen` holds closed ones.
            @open |= @seen if @missing.nil?
            @seen = []
            @idle = @blind_now = 0
            @after = @missing = nil
            @began = Time.current.to_i
          end

          def turn_page(ids, after)
            @idle = (ids - @seen).any? ? 0 : @idle + 1
            @seen |= ids
            @after = (after if @idle < IDLE_PAGES)
          end

          # The last of the steps was the end.
          def finish
            @readings += 1
            @done = true
          end

          def closed_due?
            (@readings % CLOSED_EVERY).zero?
          end

          def parse(cursor)
            kept = JSON.parse(cursor.to_s)
            kept.is_a?(Hash) ? kept : {}
          rescue JSON::ParserError
            {}
          end
        end
      end
    end
  end
end
