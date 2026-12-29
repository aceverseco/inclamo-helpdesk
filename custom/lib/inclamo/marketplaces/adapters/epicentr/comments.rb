# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Epicentr
        # All comments of an order, page by page. Epicentr counts pages by places,
        # so a comment that is written or deleted between two of them moves the
        # others, and one would be missed or read twice. Therefore each page
        # begins with the last comments of the page before.
        module Comments
          # Epicentr may give fewer than it is asked for, but no fewer than it
          # gives by itself, unless there are no more.
          SHORTEST_PAGE = 25
          # More than any order has: the answers have no end. Well below what may be
          # asked in a minute, so that one order does not keep all shops waiting.
          MOST_PAGES = 20

          class << self
            # Yields the place a page begins at, for its [comments, `total`]. The
            # documents call `total` the number of items returned, so it does not
            # say that there are no more, but it may say that there are.
            def all
              rows, total = yield(0)
              page = rows
              asked = 1
              while page.size >= SHORTEST_PAGE || total > rows.size
                raise Error::InvalidResponse, 'the comments of an order of epicentr have no end' if (asked += 1) > MOST_PAGES

                again = ending(rows)
                page, total = yield(rows.size - again.size)
                moved! unless same?(page.first(again.size), again)
                break if page.size == again.size

                rows += page.drop(again.size)
              end
              rows
            end

            private

            def moved!
              raise Error::Unavailable, 'the comments of an order of epicentr moved while they were read'
            end

            # The last comment and the one before it. Where the last ones are
            # equal, the one before those: equal ones look the same when they
            # have moved. Always fewer than a page has.
            def ending(rows)
              equal = rows.reverse_each.take_while { |row| same?([row], rows.last(1)) }
              rows.last([equal.size + 1, SHORTEST_PAGE - 1].min)
            end

            def same?(some, others)
              some.map { |row| known_by(row) } == others.map { |row| known_by(row) }
            end

            def known_by(row)
              row.is_a?(Hash) ? Comment.new(row).known_by : row
            end
          end
        end
      end
    end
  end
end
