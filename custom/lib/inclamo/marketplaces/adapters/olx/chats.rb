# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Olx
        # The chats of an account: finding those that changed and reading them.
        # OLX tells no time of a chat's last message, no "since" and no order,
        # only how many messages a chat has and how many of them are unread. So
        # both numbers are compared, and the list is looked at from its beginning
        # each time and page by page further on. Nothing here marks a chat as read.
        module Chats
          include Values

          # The most chats asked for at once. OLX names no number, and may give
          # fewer.
          PAGE = 50
          # How many chats of the first reading are looked into for one page of it,
          # and after how many seconds no other is begun.
          LOOKED_INTO = 20
          LOOKING = 15
          # After so many tries of a chat, an hour of them, what OLX counts and does
          # not have when it is asked for the rest is taken for gone.
          TRIES = 6
          # After so many pages that did not come a round of the list is over, and
          # after so many rounds that missed some the settings page says so.
          PAGES_MISSED = 3
          ROUNDS_MISSED = 3
          # How long the list is taken for one page when it was one.
          REST = 5.minutes
          MARKER = /\A(\d+):(\d+)\z/
          # A uuid, or whatever OLX may name a chat or a message by.
          NAME = /\A[\w-]{1,64}\z/
          # Of a person or an advert. 0 is nobody's.
          NUMBER = /\A[1-9]\d{0,18}\z/
          # A file with this status may be there: the access may have ended, or
          # OLX shut us out.
          NOT_NOW = [401, 403].freeze

          # By how much OLX's clock may be ahead of ours.
          CLOCKS_DIFFER = 5.minutes

          # The messages OLX shows of a chat, the oldest first. `short`: it counts
          # more of them. `ended`: asked for the rest it had nothing. That alone
          # does not say that there is none: its numbers may be a moment ahead of its
          # messages.
          Told = Struct.new(:entries, :short, :ended) do
            # How many of so many unread messages may be missing.
            def hidden(unread)
              short ? [unread - entries.count(&:unread?), 0].max : 0
            end

            def since(time)
              entries.select { |entry| entry.written_at >= time }
            end
          end

          # The pages of the list that did not come: how many in this round, and
          # for how many rounds before it, one after another, some did not.
          Missed = Struct.new(:pages, :rounds) do
            def one_more
              self.class.new(pages + 1, rounds)
            end

            def too_many?
              pages >= PAGES_MISSED
            end

            # As the next round begins with it.
            def round_over
              self.class.new(0, pages.zero? ? 0 : rounds + 1)
            end

            def nothing?
              (pages + rounds).zero?
            end

            def problem
              'other' if rounds + pages.clamp(0, 1) >= ROUNDS_MISSED
            end
          end

          # The cursor is one of
          #   first 50                    the first reading, and where it goes on;
          #   next 100                    later on: which page is looked at besides
          #                               the first one, 0 for the second;
          #   rest 2026-12-28T10:05:00Z   there is no second page, and until then
          #                               it is not looked for.
          # The first two have what is Missed behind them, where something is:
          # "next 150 1 2".
          def list(_feed, cursor:)
            way, place, pages, rounds = cursor.to_s.split
            missed = Missed.new(pages.to_i, rounds.to_i)
            %w[next rest].include?(way) ? later_reading(way, place, missed, cursor) : first_reading(place.to_i, missed)
          end

          # One call for a chat that has a conversation here. Before it has one,
          # three more tell who writes, and about what. A reply is sent or looked
          # for between two readings of the list, so there OLX is asked anew how
          # many messages the chat has.
          def read(thread, since:)
            return new_chat(thread, since) unless thread.conversation_id

            counts = purpose == :reply ? numbers(chat_of(thread)) : counted(thread.seen_marker)
            reading(thread, messages(thread.external_id, counts.first), counts, since)
          end

          # The access goes along only to OLX's own address: a CV may be kept
          # elsewhere.
          def open_file(remote_file, &)
            return download(remote_file, &) unless own_address?(remote_file.ref)

            begin
              download(remote_file, headers: headers.merge('accept' => '*/*'), &)
            rescue Error::NotFound => e
              raise unless NOT_NOW.include?(e.http_status)

              # An ordinary call raises what holds for all of them.
              data('/users/me')
              raise Error::Unavailable.new('olx does not give the file now', http_status: e.http_status), cause: nil
            end
          end

          private

          # --- the list -----------------------------------------------------

          # All chats as they are, until an empty page. What is unread is looked
          # into, for the time of its last message is all that tells whether it
          # was written since the account was connected. The next page begins with
          # the first chat that was not. A page that does not come is passed over,
          # or nothing would be filed while it does not: a chat that is seen later
          # for the first time is read by itself, and opens nothing if it is old.
          def first_reading(offset, missed)
            page = offset.zero? ? chats(0) : further_page(offset) { say("goes no further in its list of chats than #{offset}") }
            missed = missed.one_more if page.nil?
            over = page ? page.empty? : missed.too_many?
            return Page.new(threads: [], cursor: cursor_at('next', 0, missed.round_over), complete: true) if over

            seen = look_into(page.to_a)
            Page.new(threads: seen.compact, cursor: cursor_at('first', offset + (page ? seen.size : PAGE), missed), complete: false)
          end

          # The rows of a page from its beginning, as far as it went: a summary
          # each, or nil for one that is no chat. Where OLX stops answering, what
          # it has told is kept, and the next page meets the trouble by itself.
          def look_into(page)
            seen = []
            unread = 0
            ends_at = seconds + LOOKING
            page.each do |chat|
              if unread?(chat)
                break if unread == LOOKED_INTO || (unread.positive? && seconds >= ends_at)

                unread += 1
                time = last_written(chat)
              end
              seen << (summary(chat, time) if chat?(chat))
            end
            seen
          rescue Error
            seen.empty? ? raise : seen
          end

          # The first page has all that is new if the list begins with the latest
          # change. If it does not, the pages looked at in turn come to it.
          def later_reading(way, place, missed, cursor)
            first = chats(0)
            offset = [way == 'next' ? place.to_i : 0, first.size].max
            resting = way == 'rest' && Time.zone.parse(place).future?
            if first.any? && !resting
              further = further_page(offset)
              cursor, missed = after(offset, further&.size, first.size, missed)
            end
            # A chat that moved between the two calls: the later one knows more.
            seen = [*first, *further].select { |chat| chat?(chat) }.index_by { |chat| chat['uuid'] }
            Page.new(threads: seen.values.map { |chat| summary(chat) }, cursor: cursor, complete: true, problem: missed.problem)
          end

          # The rows from there on: none where the list ends for us, as OLX goes
          # no further (then the block is told), and nil when they do not come.
          # What the first page has does not wait for them.
          def further_page(offset)
            chats(offset)
          rescue Error::Refused, Error::NotFound
            yield if block_given?
            []
          rescue Error::Unavailable, Error::Timeout => e
            say("did not give its chats from #{offset} on: #{e.class.name}")
            nil
          end

          # Where the list goes on, and what was missed of it by then. The step is
          # what came, not what was asked for: OLX may give less. A page that did
          # not come is passed over, and the next round comes back to it. Where
          # several do not, the list may have no end, so the round has one.
          def after(offset, came, first, missed)
            missed = missed.one_more if came.nil?
            goes_on = came ? came.positive? : !missed.too_many?
            return [cursor_at('next', offset + (came || first), missed), missed] if goes_on

            missed = missed.round_over
            one_page = offset == first && missed.nothing?
            [one_page ? "rest #{(Time.current + REST).utc.iso8601}" : cursor_at('next', 0, missed), missed]
          end

          def cursor_at(way, offset, missed)
            [way, offset, *(missed.to_a unless missed.nothing?)].join(' ')
          end

          # The rows of a page. Not all of them need be of use; when none is, OLX
          # answers in another form.
          def chats(offset)
            rows = data('/threads', query: { offset: offset, limit: PAGE })
            raise Error::InvalidResponse, 'olx answered without chats' unless rows.is_a?(Array) && (rows.empty? || rows.any? { |row| chat?(row) })

            rows
          end

          def chat?(row)
            row.is_a?(Hash) && row['uuid'].is_a?(String) && row['uuid'].match?(NAME) && numbers(row).all?
          end

          def unread?(chat)
            chat?(chat) && numbers(chat).last.positive?
          end

          # How many messages a chat has, and how many of them are unread: OLX may
          # name no number for none. Nil for what is no number.
          def numbers(chat)
            [chat['total_count'], chat['unread_count'] || 0].map do |value|
              number = Integer(value.to_s, 10, exception: false)
              number unless number&.negative?
            end
          end

          # Outside the first reading the time is not known, and not guessed.
          def summary(chat, last_message_at = nil)
            ThreadSummary.new(site: nil, kind: 'chat', external_id: chat['uuid'], marker: numbers(chat).join(':'),
                              last_message_at: last_message_at, buyer: buyer(chat), subject: nil, account_id: nil, messages: nil)
          end

          # A chat that cannot be looked into counts as new: it is then read by
          # itself, and does not hold up the others. So does one whose unread
          # messages are not all among those OLX shows.
          def last_written(chat)
            total, unread = numbers(chat)
            told = messages(chat['uuid'], total)
            told.entries.empty? || told.hidden(unread).positive? ? Time.current : told.entries.map(&:written_at).max
          rescue Error::Unreachable
            raise
          rescue Error::NotFound, Error::Refused, Error::Unavailable, Error::Timeout
            Time.current
          end

          # --- a chat -------------------------------------------------------

          def chat_of(thread)
            data("/threads/#{thread.external_id}").tap do |chat|
              raise Error::InvalidResponse, 'olx answered without the chat' unless chat?(chat)
            end
          end

          # A chat the seller began about an advert OLX does not show us is his
          # own purchase: it has nothing for the helpdesk. It takes both, for a
          # deleted advert alone must not hide a buyer. While OLX counts more than
          # it shows, an earlier message may be missing, and who began is open; in
          # the end the chat comes in rather than hide a buyer.
          def new_chat(thread, since)
            chat = chat_of(thread)
            counts = numbers(chat)
            told = messages(thread.external_id, counts.first)
            begun_here = told.entries.first&.shops?
            about = subject(chat, begun_here)
            if begun_here && about.nil?
              return Reading.new(messages: [], closed: false) unless told.short
              raise Error::InvalidResponse, 'olx does not show how a chat began' if thread.failures < TRIES

              about = subject(chat, false)
            end

            reading = reading(thread, told, counts, since, about)
            # Nobody is asked about where there is nothing to file.
            reading.messages.empty? ? reading : reading.with(buyer: buyer(chat, named: true))
          end

          # A chat has more messages than when it was last read, or was never read
          # and hides an unread one; and nothing it shows is new by its time. Then
          # OLX's clock or its pages are not what we take them for, and to go on
          # would be to lose a message without a word. Where something is new, but
          # OLX does not show all, the engine is told how much there should be: it
          # knows what it has.
          def reading(thread, told, counts, since, about = nil)
            before = counted(thread.read_marker).first
            more = before ? counts.first.to_i - before : told.hidden(counts.last)
            more = 0 if given_up?(thread, told)
            news = told.since([since, connection.started_at].max.floor).size
            nothing_new!(thread, told) if more.positive? && news.zero?

            short = more + (before ? 0 : news) if told.short && more.positive?
            Reading.new(messages: told.since(since.floor).map { |entry| entry.message(about) }, closed: false, short: short || false)
          end

          def nothing_new!(thread, told)
            raise Error::InvalidResponse, 'a chat of olx has grown and shows nothing new' unless before_erasure?(thread, told)
          end

          # What OLX counts and never shows is no longer waited for.
          def given_up?(thread, told)
            told.short && told.ended && thread.failures >= TRIES
          end

          # Whether what is new in a chat was written before its buyer was erased
          # here: OLX shows all it counts, and none of it is newer.
          def before_erasure?(thread, told)
            !told.short && thread.conversation_id.nil? && thread.erased_at.present?
          end

          # The two numbers a marker of ours stands for; the first is nil without one.
          def counted(marker)
            total, unread = MARKER.match(marker.to_s)&.captures
            [total&.to_i, unread.to_i]
          end

          # All messages of a chat. OLX names no parameters for them, so none are
          # sent until fewer have come than the chat has; then the rest is asked
          # for by `offset`, until nothing new comes.
          def messages(name, total)
            told = {}
            came = 0
            loop do
              rows = message_rows(name, came)
              before = told.size
              came += rows.to_a.size
              rows.to_a.grep(Hash).map { |row| Entry.new(row, time_zone) }.each { |entry| told[entry.id] ||= entry }
              return Told.new(in_order(told.values), told.size < total.to_i, rows == []) if [before, total].include?(told.size)
            end
          end

          # Nil where OLX does not take an offset.
          def message_rows(name, offset)
            rows = data("/threads/#{name}/messages", query: { offset: offset }.reject { offset.zero? })
            raise Error::InvalidResponse, 'olx answered without messages' unless rows.is_a?(Array) && (rows.empty? || rows.any?(Hash))

            rows
          rescue Error::Refused, Error::NotFound
            raise if offset.zero?

            nil
          end

          # By their times; those of one second as OLX has them, whichever end its
          # list begins at.
          def in_order(told)
            return told if told.empty?

            timed = told.select(&:sent_at)
            raise Error::InvalidResponse, 'olx answered without times' if timed.empty?

            newest_first = timed.first.after?(timed.last)
            told = told.reverse if newest_first
            told.reverse.inject(Time.current + CLOCKS_DIFFER) { |later, entry| entry.settle!(later) }
            date(told, in_turn: newest_first || timed.last.after?(timed.first))
            told.sort_by.with_index { |entry, place| [entry.written_at, place] }
          end

          # A message without a time has that of the one after it, and the last is
          # of now: dated earlier, a new one would pass for one of the past. So
          # each of them is of now where nothing tells which end is the last.
          def date(told, in_turn:)
            told.reverse.inject(Time.current) { |later, entry| entry.written_at ||= in_turn ? later : Time.current }
          end

          # The name costs a call of its own. A chat whose other side OLX does not
          # name is a buyer by itself.
          def buyer(chat, named: false)
            number = chat['interlocutor_id'].to_s[NUMBER]
            Buyer.new(key: number || chat['uuid'], name: (name_of(number) if named && number), phone: nil, attributes: {})
          end

          def name_of(number)
            user = given { data("/users/#{number}") }
            line(user['name']) if user.is_a?(Hash)
          rescue Error::Unavailable, Error::Timeout
            nil
          end

          # What the chat is about, or nil where OLX does not show the advert: it
          # is somebody else's, or was deleted. For a chat the seller began that
          # makes the difference, so there a clear answer is waited for; otherwise
          # the advert's number will do.
          def subject(chat, begun_here)
            number = chat['advert_id'].to_s[NUMBER] || return
            advert = given { data("/adverts/#{number}") }
            return if advert.nil? && begun_here

            told = advert.is_a?(Hash) && advert['id'].to_s == number ? advert : {}
            raise Error::InvalidResponse, 'olx answered without the advert' if told.empty? && begun_here

            Subject.new(type: 'advert', id: number, title: line(told['title']), url: line(told['url'])&.slice(%r{\Ahttps?://\S+\z}))
          rescue Error::Unavailable, Error::Timeout
            raise if begun_here

            Subject.new(type: 'advert', id: number, title: nil, url: nil)
          end

          # What OLX will not give, whoever asks again: nil. An application that
          # OLX does not take is no answer to the question.
          def given
            yield
          rescue Error::NotFound, Error::Refused
            nil
          rescue Error::Forbidden => e
            raise if e.problem == :application_refused

            nil
          end

          def line(value)
            value.delete("\u0000").squish.first(255).presence if value.is_a?(String)
          end

          def time_zone
            @time_zone ||= ActiveSupport::TimeZone[COUNTRIES.dig(country, :time_zone) || without_application]
          end

          def seconds
            Process.clock_gettime(Process::CLOCK_MONOTONIC)
          end

          # For what the engine cannot see: the reading itself went well.
          def say(words)
            Rails.logger.warn("[inclamo] olx of connection #{connection.id} #{words}")
          end

          def own_address?(address)
            place = ->(url) { URI.parse(url.to_s).then { |uri| [uri.scheme, uri.hostname, uri.port] } }
            place.call(address) == place.call(base_url)
          rescue URI::InvalidURIError
            false
          end
        end
      end
    end
  end
end
