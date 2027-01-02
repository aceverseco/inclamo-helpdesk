# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Monomarket
        # The messages of one request, put together from the pages of the answer
        # and brought into their order, which monomarket does not promise.
        #
        # Nor does it promise the time of a message. One without a time is known by
        # its place: up to the message the request was read to before (`read_to`)
        # it is as old as the one before it; behind that it is new, and no older
        # than now or the next one that has a time. Taken for as old as its
        # neighbour, a new one would be left out as the shop's past.
        class History
          # The message the request itself names as its last has its place also when
          # the pages do not show it yet. `read_to` is a message's number, or nil.
          def initialize(ticket, read_to)
            @last = ticket.last_message
            @begun_at = ticket.created_at
            @read_to = read_to
            @told = {}
            @idle = 0
          end

          def add(rows)
            before = @told.size
            rows.each { |row| Entry.new(row).then { |entry| @told[entry.id] ||= entry } }
            @idle = @told.size > before ? 0 : @idle + 1
          end

          # Whether the pages show nothing new any more.
          def idle?
            @idle >= IDLE_PAGES
          end

          # [RemoteMessage] written at or after `since`, the earliest first, and
          # those that do not say when.
          def messages(since)
            timed.select { |entry, _at| entry.sent_at.nil? || entry.sent_at >= since.floor }.map { |entry, at| entry.message(at) }
          end

          # The number of the latest message, or nil.
          def last_id
            timed.last&.first&.id
          end

          private

          def entries
            @last && !@told.key?(@last.id) ? in_answers_order + [@last] : in_answers_order
          end

          # Turned round where the answer begins with the newest.
          def in_answers_order
            newest_first? ? @told.values.reverse : @told.values
          end

          # By the times. Where they do not differ, by the end at which the
          # request's last message stands, and then by the ids, which grow in
          # monomarket's examples; it does not promise that they do.
          def newest_first?
            times = @told.values.filter_map(&:sent_at)
            return times.first > times.last if times.uniq.many?

            ends = @told.keys.values_at(0, -1)
            return ends.first == @last.id if @last && ends.include?(@last.id)

            numbers = @told.keys.map { |id| Integer(id, 10, exception: false) }
            numbers.any? && numbers.all? && numbers.first > numbers.last
          end

          # [entry, its time] by the time, and those of one moment as they stand
          # in the answer.
          def timed
            @timed ||= entries.then do |entries|
              entries.zip(times(entries)).sort_by.with_index { |(_entry, at), place| [at, place] }
            end
          end

          def times(entries)
            told = entries.map(&:sent_at)
            # In an answer without any order a place says nothing.
            return told.map { |at| at || Time.current } unless told.compact == told.compact.sort

            place = entries.index { |entry| entry.id == @read_to }
            before = told.first(place ? place + 1 : 0)
            news = filled(told.drop(before.size).reverse, Time.current).reverse
            filled(before, [*before, @begun_at, *news, Time.current].compact.first) + news
          end

          # Each that is missing is the one before it, and the first is `time`.
          def filled(times, time)
            times.map { |at| time = at || time }
          end
        end
      end
    end
  end
end
