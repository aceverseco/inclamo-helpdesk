# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Epicentr
        # Where the list of orders goes on, kept as the list's cursor:
        #   :all     the first reading, page after page. `first` is the order it
        #            began with: when that one comes again, the list has gone round;
        #   :newest  a reading begins with the newest orders, and `page` is the one
        #            whose turn comes after them, nil for the one right behind;
        #   :older   the newest were looked at, and the turn of `page` has come;
        #            `begins` when it is the one right behind them.
        #
        # `page` is Epicentr's own cursor. It goes with the day the orders were
        # asked from, which is another one tomorrow, so that is kept beside it.
        #
        # A reading may stop in its middle, at the time `at`. The first one goes on
        # behind what it has shown and never begins anew: what it shows twice counts
        # as the shop's past, with what was written meanwhile. A later one takes
        # its next step when it goes on soon, and after a longer time looks at the
        # newest orders again, so that a page that keeps failing does not keep
        # them from being seen. For the same reason the first one ends without a
        # page that is `overdue?`. A page Epicentr `named` long ago and has not given
        # since is given up in the end: nothing says how long it knows one.
        Place = Data.define(:step, :page, :day, :begins, :first, :named, :at) do
          def self.all(page = nil, day = today, first = nil)
            now = Time.current.to_i
            new(step: :all, page: page, day: day, begins: false, first: first, named: now, at: now)
          end

          def self.newest(page = nil, day = nil, named = nil)
            now = Time.current.to_i
            new(step: :newest, page: page, day: (day if page), begins: false, first: nil, named: named || now, at: now)
          end

          def self.today
            (Time.current.utc - WINDOW).to_date.iso8601
          end

          def self.read(cursor)
            kept = JSON.parse(cursor.to_s).symbolize_keys
            new(**kept, step: kept.fetch(:step).to_sym).go_on
          rescue JSON::ParserError, NoMethodError, KeyError, ArgumentError
            all
          end

          def go_on
            return self if step == :all || (step == :older ? soon? : !given_up?)

            begins || given_up? ? self.class.newest : self.class.newest(page, day, named)
          end

          # Whether Epicentr named the page in the step before this one.
          def just_named?
            step == :all ? soon? : begins
          end

          # Whether the first reading has waited for its page long enough.
          def overdue?
            page.present? && named < self.class::WAITED_FOR.ago.to_i
          end

          def given_up?
            page.present? && named < self.class::KEPT.fetch(step).ago.to_i
          end

          # After the newest orders, behind which `following` is.
          def turn(following)
            now = Time.current.to_i
            with(step: :older, page: page || following, day: day || self.class.today, begins: page.nil?, named: page ? named : now, at: now)
          end

          def to_s
            to_h.to_json
          end

          private

          def soon?
            at > self.class::SOON.ago.to_i
          end
        end

        # Shorter than the time between two readings.
        Place::SOON = 4.minutes
        Place::WAITED_FOR = 1.hour
        Place::KEPT = { all: 1.day, newest: 1.hour, older: 1.hour }.freeze
      end
    end
  end
end
