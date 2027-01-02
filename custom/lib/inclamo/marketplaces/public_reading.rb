# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # One reading of a public list (capability rozetka-questions-and-reviews). No
    # platform tells what has changed in such a list, so it is read over and over:
    # each time its first page, where a new question is, and a few of the others in
    # turn, where an old one may have got an answer. The row's cursor is the page
    # to go on with.
    class PublicReading
      # Pages beside the first one.
      IN_TURN = 4
      # How far back the list is read. At first that is what a shop has when it is
      # connected; as time goes on, the end of the list moves along.
      PAST = 30.days
      FOLLOWED = 60.days

      def initialize(connection, row, feed)
        @connection = connection
        @row = row
        @feed = feed
        @since = [connection.started_at, FOLLOWED.ago].max - PAST
        @intake = PublicIntake.new(connection)
      end

      # The block makes one call to the platform: it yields the adapter. Answers
      # whether all was written down: not where the shop was stopped meanwhile, or
      # got another key.
      def call(&)
        first = page(1, &)
        return @intake.page!(@row, first, nil) if first.last
        return false unless @intake.page!(@row, first, place, over: false)

        in_turn(place, &)
      end

      private

      # Until all of the others were read, or enough of them for this time.
      def in_turn(start, &)
        number = start
        IN_TURN.times do
          shown = page(number, &)
          number = shown.last ? 2 : number + 1
          return false unless @intake.page!(@row, shown, number)
          break if number == start
        end
        true
      end

      def page(number)
        yield(->(adapter) { adapter.public_page(@feed, number: number, since: @since) })
      end

      def place
        [@row.cursor.to_i, 2].max
      end
    end
  end
end
