# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Rozetka
        # Where the reading of a list of chats stands. Rozetka has no cursor of
        # its own: the list is asked for with the latest changed chat first, and
        # read until its chats are older than what was read before.
        #
        #   since   the time of the latest chat of the reading before;
        #   page    the page to ask for;
        #   newest  the latest chat of this reading so far, or nil once a chat
        #           may have been missed;
        #   total   the number of chats when its last page came.
        #
        # The times are Rozetka's own texts, so it does not matter here which
        # zone they are of. As the engine keeps it: the first alone between two
        # readings, all four while pages of one are still to come.
        #
        # Where a chat may have been missed, or nobody can tell where the list
        # ends, this reading still comes to its end, so that what it found is
        # filed; but the place stays, and the next one reads the same again.
        Place = Data.define(:since, :page, :newest, :total) do
          # The place a cursor names. Without one the reading begins a day before
          # the shop was connected: enough to know the chats that are going on.
          def self.at(cursor, started_at)
            since, page, newest, total = cursor.to_s.split('|')
            return start(Clock.shown(started_at - 1.day)) unless Clock.text(since)
            return start(since) unless page.to_i.positive?

            new(since: since, page: page.to_i, newest: newest.presence, total: total.presence&.to_i)
          end

          def self.start(since)
            new(since: since, page: 1, newest: nil, total: nil)
          end

          # The day to ask for chats from. The list goes by the last change of a
          # chat and we by its last message, which may not be the same: a day more.
          def day
            (Date.iso8601(since[0, 10]) - 1).iso8601
          end

          # The place after a page (Found): `complete?` when it is the last one.
          def after(found)
            latest = [newest, *found.chats.filter_map(&:updated)].compact.max unless moved_up?(found)
            ended = behind?(found.chats) || last?(found)
            return with(page: page + 1, newest: latest, total: found.total) if !ended && more?(found)

            self.class.start([since, (reached(latest) if ended)].compact.max)
          end

          def complete?
            page == 1
          end

          def to_s
            complete? ? since : [since, page, newest, total].join('|')
          end

          private

          # Whether chats were taken out of the list between two pages, this one
          # or an earlier: the others have moved up, past the place we are at.
          def moved_up?(found)
            return false if page == 1

            newest.nil? || fewer?(found.total, total) || fewer?(found.pages, page)
          end

          def fewer?(now, before)
            now && before && now < before
          end

          # Without the number of pages a full one tells nothing: after the last
          # page the last one may come again.
          def last?(found)
            found.pages ? page >= found.pages : found.chats.size < PAGE
          end

          # Whether to ask for the next page: not where nobody says how many there
          # are, and not after an empty one.
          def more?(found)
            found.pages.present? && found.chats.any?
          end

          # A time that is still to come would hide everything until then.
          def reached(latest)
            [latest, Clock.shown(Time.current)].min if latest
          end

          # Whether the page goes back past what was read before, and a little
          # more: a chat may be shown a moment later than one changed after it.
          # Its last two chats say so together: one alone may have changed
          # without a message, and shows an older time than its place has.
          def behind?(chats)
            oldest = chats.filter_map(&:updated).last(2)
            oldest.any? && oldest.max < Clock.before(since, self.class::OVERLAP)
          end
        end
        Place::OVERLAP = 5.minutes
      end
    end
  end
end
