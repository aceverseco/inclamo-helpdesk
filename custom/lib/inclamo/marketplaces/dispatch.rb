# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Finds the lists that are due and queues one reading a shop for them
    # (capability marketplace-inbound). Each list has its own time. It is moved
    # on before the reading is queued, so a reading that is lost, or never
    # comes to an end, is made up for by the next one. Two dispatchers at once
    # take different lists.
    class Dispatch
      # sidekiq-cron looks at its schedule at uneven moments, up to one and a
      # half times as far apart as it is told: this far ahead a list is taken,
      # so that it is read at its second also then. Sidekiq itself looks for
      # jobs that have a time about every five seconds, so nothing is taken
      # ahead where the dispatcher comes as often.
      AHEAD = 1.5
      SIDEKIQ_LOOKS_EVERY = 5

      Turn = Data.define(:connection_id, :feed_ids, :due_at)

      def self.call
        new.call
      end

      def call
        turns.each do |turn|
          job = turn.due_at > Time.current ? PollJob.set(wait_until: turn.due_at) : PollJob
          job.perform_later(turn.connection_id, turn.feed_ids, turn.due_at)
        end
      end

      private

      def turns
        Inclamo::MarketplaceFeed.transaction do
          taken = due.filter_map { |row| take(row) }
          taken.group_by { |row, _at| row.connection_id }.map do |connection_id, rows|
            Turn.new(connection_id: connection_id, feed_ids: rows.map { |row, _at| row.id }, due_at: rows.map(&:last).min)
          end
        end
      end

      def ahead
        seconds = Pace.dispatch_seconds
        Time.current + (seconds > SIDEKIQ_LOOKS_EVERY ? seconds * AHEAD : 0)
      end

      def due
        feeds = Inclamo::MarketplaceFeed.where(connection_id: Inclamo::MarketplaceConnection.readable.select(:id))
        feeds.where(next_poll_at: nil).or(feeds.where(next_poll_at: ..ahead)).order(:id).lock('FOR UPDATE SKIP LOCKED').preload(:connection).to_a
      end

      # [the list, when it is due], or nil for a list this version does not read.
      def take(row)
        platform = Marketplaces.adapter_class(row.connection.platform)
        feed = Marketplaces.feeds(row.connection).find { |one| one.key == row.key } unless platform.reading_not_built?
        return unless feed

        now = Time.current
        at = [row.next_poll_at, now].compact.max
        row.update!(next_poll_at: Pace.next_turn(feed, row) + (at - now))
        [row, at]
      end
    end
  end
end
