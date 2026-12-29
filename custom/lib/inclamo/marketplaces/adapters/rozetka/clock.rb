# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Rozetka
        # Rozetka's times: "2026-12-28 10:00:00", with a fraction of a second or
        # without, and no zone. Its own examples fit the clocks of Kyiv; nothing
        # says so. Places in a list are therefore compared as the texts they are
        # (Place), and only what is shown or compared with our clock is turned
        # into a time.
        module Clock
          ZONE = 'Europe/Kyiv'
          WRITTEN = /\A(\d{4}-\d\d-\d\d)[ T](\d\d:\d\d:\d\d)(\.\d+)?\z/
          FORMAT = '%Y-%m-%d %H:%M:%S'
          # The clocks of two machines are never quite the same.
          DIFFERENCE = 5.minutes

          module_function

          # The time meant, in UTC, or nil for a text of another form. An hour
          # comes twice when summer time ends, and nothing tells which one is
          # meant: it is the later one, unless that is still to come. Taken for
          # the earlier one, a new message would look an hour old.
          def time(value)
            local = local(value) || return
            possible = zone.tzinfo.periods_for_local(local).map { |period| local - period.observed_utc_offset }
            # There is no such hour in the night summer time begins.
            return zone.local_to_utc(local + 1.hour) if possible.empty?

            possible.select { |time| time <= DIFFERENCE.from_now }.max || possible.min
          end

          # The same text in one form, to compare it with others; nil for no time.
          def text(value)
            local(value)&.strftime(FORMAT)
          end

          # What Rozetka's clock shows at `time`.
          def shown(time)
            time.in_time_zone(zone).strftime(FORMAT)
          end

          # The text of so many seconds before. In the hour that comes twice the
          # clock goes back by an hour, so it is an hour more.
          def before(text, seconds)
            local = local(text)
            twice = zone.tzinfo.periods_for_local(local).many?
            (local - seconds - (twice ? 1.hour : 0)).strftime(FORMAT)
          end

          # The clock's face, as if it were UTC. Time alone would take the 31st
          # of February for a day in March.
          def local(value)
            day, hour, fraction = WRITTEN.match(value)&.captures if value.is_a?(String)
            Time.iso8601("#{day}T#{hour}#{fraction}Z") if day && Date.iso8601(day)
          rescue ArgumentError
            nil
          end

          def zone
            ActiveSupport::TimeZone[ZONE]
          end
        end
      end
    end
  end
end
