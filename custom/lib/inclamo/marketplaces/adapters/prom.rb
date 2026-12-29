# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      # Prom.ua (https://public-api.docs.prom.ua), and Bigl, a site of the same
      # owner that one key opens with it. The seller makes the key in the
      # cabinet of Prom and sets its rights and its end there; no call names the
      # shop, the rights or the end. The shop's number is only inside the names
      # of its dialogs.
      class Prom < Adapter
        BASE_URL = 'https://my.prom.ua/api/v1'
        # The sites one key opens, by the site of a dialog here, and what the
        # API calls them (`project`). No answer names the site it is of, so each
        # is read as a list of its own, and every request says which it means.
        SITES = { 'prom' => 'promua', 'bigl' => 'biglua' }.freeze
        TITLES = { 'prom' => 'Prom.ua', 'bigl' => 'Bigl' }.freeze
        # The most dialogs, and the most messages, one answer holds.
        ROOMS = 20
        MESSAGES = 100
        # The documents do not say whether `date_from` takes in its own second,
        # so it is always asked from the second before.
        SECOND = 1.second
        # How far back a list reaches over what it has read: a message may be
        # shown a little later than one that was written after it.
        OVERLAP = 5.minutes
        # A message that is corrected keeps the time it was sent at, which is
        # what the lists go by. So with one list in TURNS begins a look a day
        # back, and an hour more for the time until the next one.
        TURNS = 10
        FAR_BACK = 25.hours
        TIME = '%Y-%m-%dT%H:%M:%S'
        # A list's cursor: the time read up to; after a page with more behind it
        # the offset to go on with, right from that time; how many lists have
        # begun since the last look back did; and while one goes on, the time and
        # the offset of its next page. An earlier version wrote only the first two.
        CURSOR = /\A(\S+)(?: (\d+))?(?: #(\d+))?(?: <(\S+) (\d+))?\z/
        # {user}_{company}_buyer: who writes, and to which shop.
        ROOM = /\A(\d+)_(\d+)_buyer\z/
        # The group of rights the chat calls need.
        CHAT = :chat
        # Prom takes pictures and documents by one call, a kind of them at a time.
        PICTURE = %r{\Aimage/}
        # A file of the largest size takes longer to leave than a text.
        FILE_TIME_LIMIT = 60 # seconds
        # Two users: one dialog may be a chat with another seller, and its
        # name holds that seller's number. Another number has to be ahead by as
        # many before it takes the place of the one that was certain.
        CERTAIN_FROM = 2
        # What Prom answers to a reply when the shop has no chat.
        CHAT_OFF = /\Achat is disabled\b/i

        def self.key
          'prom'
        end

        def self.title(site = nil)
          TITLES.fetch(site, TITLES[key])
        end

        def self.channel(site)
          SITES.key?(site) ? site : key
        end

        def self.several_sites
          SITES.keys
        end

        def self.counterpart
          :buyer
        end

        def self.credential_fields
          [Field.new(name: 'token', secret: true, required: true, kind: :text),
           Field.new(name: 'credential_expires_on', secret: false, required: false, kind: :date)]
        end

        # Not every shop sells on Bigl.
        def self.feeds(_connection)
          [Feed.new(key: 'prom', seconds: 30, right: CHAT), Feed.new(key: 'bigl', seconds: 60, optional: true, right: CHAT)]
        end

        # The number under which at least two users have dialogs, and more of
        # them than under any other. One that is ahead of the known number by less
        # than CERTAIN_FROM makes neither certain: a few of our people who write to
        # one supplier are soon more than the buyers of a small shop, and whoever
        # has another number than the one that is taken is left out. The known one
        # had two users when it was taken, also where these do not show them.
        def self.own_account(thread_ids, known = nil)
          users = thread_ids.filter_map { |id| ROOM.match(id.to_s)&.captures }.uniq.map(&:last).tally
          users[known] = [users[known].to_i, CERTAIN_FROM].max if known
          number, most = users.max_by(&:last)
          return if most.to_i < CERTAIN_FROM || users.values.count(most) > 1

          number if known.nil? || number == known || most >= users[known] + CERTAIN_FROM
        end

        # A dialog our people began in another shop has that shop's number.
        def self.foreign?(thread_id, own_account)
          number = ROOM.match(thread_id.to_s)&.[](2)
          number && own_account.present? ? number != own_account : nil
        end

        # The API's documents forbid neither links nor contacts.
        def self.rules
          Rules.new(text_limit: 2000, split: true, links: true, contacts: true, forbidden: [], replacements: {},
                    file_types: %w[image/jpeg image/png application/pdf], file_size: 10.megabytes, files_per_reply: nil,
                    automatic_texts: Rules::AUTOMATIC_TEXTS)
        end

        # Prom names no limit; this one is ours.
        def self.requests_per_minute
          600
        end

        # The newest dialogs show that the key reads chats, and may tell whose
        # it is. Whether it may write cannot be seen without writing.
        def check
          rooms = data(:get, '/chat/rooms', query: { project: SITES['prom'], sort: 'desc', limit: ROOMS }, right: CHAT)['rooms']
          raise Error::InvalidResponse, 'prom answered without dialogs' unless rooms.is_a?(Array)

          dialogs = rooms.grep(Hash).filter_map { |room| dialog(room) }
          Identity.new(external_account_id: self.class.own_account(dialogs.map(&:external_id)), name: nil, expires_at: nil, dialogs: dialogs)
        end

        # One request brings the new messages of all dialogs of a site, so an
        # ordinary reading needs no other. The first one begins where the shop was
        # connected. While a look back goes on, each page brings one of it too.
        def list(feed, cursor:)
          from, offset, turn, back = place(cursor)
          entries, more = history(feed.key, from: from, offset: offset)
          goes_on = further(entries, from, offset) if more
          up_to = goes_on ? at(*goes_on) : reached(entries, cursor)
          earlier, back = look_back(feed.key, back, from) if back
          Page.new(threads: summaries(feed.key, entries, earlier.to_a), complete: !more,
                   cursor: "#{up_to} ##{turn}#{" <#{at(*back)}" if back}")
        end

        def read(thread, since:)
          told = whole(thread, since.utc.floor - SECOND)
          # Another dialog's message must not get in, whatever Prom answers.
          own = told.select { |entry| entry.room == thread.external_id && (entry.sent_at.nil? || entry.sent_at >= since.floor) }
          Reading.new(messages: messages(own), closed: false, buyer: buyer(thread.site, thread.external_id, own))
        end

        # The address of a file opens without the key, so the key stays here.
        def open_file(remote_file, &)
          download(remote_file, &)
        end

        # No text goes with a file. Each file is a message of its own: Prom may
        # take several at once and does not say as how many messages they show.
        def plan(reply)
          Text.split(reply.text.to_s, self.class.rules.text_limit).map { |text| Unit.new(kind: :text, text: text, files: []) } +
            Array(reply.files).map { |file| Unit.new(kind: :files, text: nil, files: [file]) }
        end

        def deliver(thread, unit)
          room = { room_ident: thread.external_id, project: project(thread.site) }
          answer = unit.kind == :text ? send_text(room, unit.text) : send_file(room, unit.files.first)
          Delivery.new(external_id: number_in(answer), state: :accepted, reason: nil)
        end

        # A name may come back otherwise than it was sent, and one that is not
        # known again would be sent twice: a file is known by its size.
        def fingerprint(message)
          return super if message.text.present?

          super(message.with(files: Array(message.files).map { |file| file.with(name: nil) }))
        end

        private

        def send_text(room, text)
          taken('/chat/send_message', headers: headers.merge('content-type' => 'application/json; charset=utf-8'),
                                      body: room.merge(body: text).to_json, right: CHAT)
        end

        def send_file(room, file)
          form = form_with(room, file)
          taken('/chat/send_attachments', headers: headers.merge('content-type' => form.content_type), body: form.to_s, right: CHAT,
                                          time_limit: FILE_TIME_LIMIT)
        end

        # Of all that Prom may refuse a reply for, one thing the seller can put
        # right himself, and Prom does not say where.
        def taken(path, **)
          answered(:post, path, **)
        rescue Error::Refused => e
          raise unless e.reason.to_s.match?(CHAT_OFF)

          raise Error::Refused.new(e.message, reason: :chat_off, http_status: e.http_status), cause: nil
        end

        # Prom checks the type that is named with the file. It is read before the
        # request begins, so whatever our storage has against it, it has not left.
        def form_with(room, file)
          fields = room.merge(attachments_type: file.content_type.match?(PICTURE) ? 'IMAGE' : 'FILE')
          form = fields.each_with_object(Multipart.new) { |(name, value), made| made.field(name, 'text/plain; charset=utf-8', value) }
          form.file('attachments', file)
        rescue StandardError
          raise Error::Refused.new('a file of the reply could not be read', reason: :file_missing), cause: nil
        end

        # The number of the message: the documents have it under `data` in one
        # place and beside `status` in another. Without one it is known when the
        # dialog is read; an answer that is no yes leaves its fate open.
        def number_in(answer)
          data = answer['data'].is_a?(Hash) ? answer['data'] : {}
          number = data['message_id'] || answer['message_id']
          raise Error::InvalidResponse, 'prom did not say whether it took the message' unless number || answer['status'] == 'ok'

          number.to_s[/\A\d+\z/]
        end

        # All entries of a dialog from then on, page by page. A page may bring
        # nothing new and have more behind it: where a second fills it, the next
        # one begins at that second again. It is over only where a page further on
        # is the one before it: then Prom does not page as it is asked.
        def whole(thread, from)
          offset = 0
          told = {}
          page = nil
          loop do
            entries, more = history(thread.site, from: from, offset: offset, room: thread.external_id)
            entries.each { |entry| told[entry.id] ||= entry }
            before = page
            page = entries.map(&:id).sort
            return told.values if !more || (offset.positive? && page == before)

            from, offset = further(entries, from, offset)
          end
        end

        # [entries, whether there may be more]: messages of a site, or of one
        # dialog of it, the oldest first.
        def history(site, from:, offset:, room: nil)
          query = { project: project(site), date_from: from.strftime(TIME), sort: 'asc', limit: MESSAGES, offset: offset, room_ident: room }.compact
          rows = data(:get, '/chat/messages_history', query: query, right: CHAT)['messages']
          raise Error::InvalidResponse, 'prom answered without messages' unless rows.is_a?(Array)

          # An entry whose own time cannot be read has that of the one after it,
          # and the last of them is of now. Dated earlier, a new message could
          # pass for one of the dialog's past, and nobody would be told of it.
          later = Time.current.utc
          entries = rows.grep(Hash).reverse.map { |row| Entry.new(row, later).tap { |entry| later = entry.written_at } }.reverse
          [entries, rows.size >= MESSAGES]
        end

        def project(site)
          SITES.fetch(site) { raise Error::NotFound, 'prom has no such site' }
        end

        # Where a list goes on: [date_from, offset, turn, look back]. The look
        # back is [date_from, offset] of its next page, or nil where none is due.
        # It reaches also over the time the shop was connected at: a message of
        # before may stand in a conversation as its past.
        def place(cursor)
          started_at = connection.started_at.utc.floor - SECOND
          time, offset, turn, back = kept(cursor)
          return [started_at, 0, 1, nil] unless time
          return [time, offset, turn, back] if offset

          due = back.nil? && turn >= TURNS - 1
          [[time - OVERLAP, started_at].max, 0, due ? 0 : turn + 1, due ? [time - FAR_BACK, 0] : back]
        end

        # What a cursor holds, or nil where there is none.
        def kept(cursor)
          time, offset, turn, back, back_offset = CURSOR.match(cursor.to_s)&.captures
          utc = ActiveSupport::TimeZone['UTC']
          [utc.iso8601(time), offset&.to_i, turn.to_i, ([utc.iso8601(back), back_offset.to_i] if back)] if time
        end

        # One page of the look back: [entries, where it goes on]. It ends where
        # the new messages begin. New messages do not wait for old ones: whatever
        # Prom has against this page, theirs is here already, and the look back is
        # begun anew at its next turn.
        def look_back(site, back, until_then)
          from, offset = back
          entries, more = history(site, from: from, offset: offset)
          goes_on = further(entries, from, offset) if more
          [entries, (goes_on if goes_on && goes_on.first < until_then)]
        rescue Error => e
          Rails.logger.warn("[inclamo] #{self.class.key} did not give the messages of the day before of connection #{connection.id}, site #{site}: " \
                            "#{e.class.name}: #{e.message}")
          [[], nil]
        end

        def at(time, offset)
          "#{time.strftime(TIME)} #{offset}"
        end

        # The page after a full one. It begins at the last second of that page,
        # which may have been cut in its middle: which of two messages of one
        # second comes first is not promised. Only a second that fills whole
        # pages is counted through.
        def further(entries, from, offset)
          last = entries.filter_map(&:sent_at).max
          last && last - SECOND > from ? [last - SECOND, 0] : [from, offset + MESSAGES]
        end

        # The cursor after the last page: the latest time in it, but never one
        # that is still to come, or everything until then would be passed over.
        def reached(entries, cursor)
          before = kept(cursor)&.first || connection.started_at.utc
          [before, *entries.filter_map(&:sent_at)].max.clamp(..Time.current.utc).strftime(TIME)
        end

        # A dialog of the key check. No list of messages names it: it is known by
        # its name alone.
        def dialog(room)
          name = room['ident']
          return unless name.is_a?(String) && name.present? && name.size <= Entry::MAX_NAME

          ThreadSummary.new(site: self.class.key, kind: 'chat', external_id: name, marker: nil, last_message_at: Entry.time(room['date_sent']),
                            buyer: nil, subject: nil, account_id: nil, messages: nil)
        end

        # The dialogs of the new messages and of those of the look back. Between
        # the two may be messages that neither of them shows.
        def summaries(site, entries, earlier)
          here = entries.to_set(&:id)
          new, old = [entries, earlier.reject { |entry| here.include?(entry.id) }].map { |told| told.select(&:room).group_by(&:room) }
          (new.keys | old.keys).map { |room| summary(site, room, new.fetch(room, []), old.fetch(room, [])) }
        end

        # The marker is the last message's number, and the time of the latest
        # correction. A message may turn up later than one written after it: then
        # the highest number changes, and the last does not. What the dialog is
        # about is told by the new messages alone.
        def summary(site, room, new, old)
          told = (old + new).sort_by(&:order)
          marker = [told.last, told.max_by { |entry| entry.order.last }].map(&:id).uniq.join(':')
          edited_at = told.filter_map(&:edited_at).max
          marker += "@#{edited_at.strftime(TIME)}" if edited_at
          ThreadSummary.new(site: site, kind: 'chat', external_id: room, marker: marker, last_message_at: told.last.written_at,
                            buyer: buyer(site, room, told), subject: new.sort_by(&:order).filter_map(&:subject).last,
                            account_id: nil, messages: messages(old) + messages(new))
        end

        # The card of an order or a product goes with the message after it.
        def messages(told)
          about = nil
          told.sort_by(&:order).filter_map do |entry|
            next (about = entry.subject) && nil unless entry.message?

            entry.message(about).tap { about = nil }
          end
        end

        # Prom's own example shows a buyer's name and phone on a message of the
        # shop, so only the buyer's own messages are asked for them. Nothing says
        # that a user has one number on both sites: taken for one person, two
        # would see each other's name and phone.
        def buyer(site, room, told)
          own = told.select(&:buyers?).sort_by(&:order)
          number = room[ROOM, 1] || room
          Buyer.new(key: site == self.class.key ? number : "#{site}:#{number}", name: own.filter_map(&:buyer_name).last,
                    phone: own.filter_map(&:buyer_phone).last, attributes: {})
        end

        # What an answer holds.
        def data(method, path, **)
          payload = answered(method, path, headers: headers, **)
          payload['data'].is_a?(Hash) ? payload['data'] : {}
        end

        # A failure may also come with the status 200, and then only its body
        # tells.
        def answered(method, path, **)
          payload = request(method, path, **).json
          raise Error::InvalidResponse, 'prom answered in another form' unless payload.is_a?(Hash)
          raise Error::Refused.new('prom refused the request', reason: words(payload['message'])) if payload['status'] == 'error'

          payload
        end

        def words(message)
          message.to_s.squish.first(200).presence
        end

        # A key with a letter no header can carry is not one of Prom's.
        def headers
          token = credential('token').to_s
          raise Error::Unauthorized, 'this is not a key of prom' unless token.match?(/\A[\x21-\x7E]+\z/)

          { 'authorization' => "Bearer #{token}", 'accept' => 'application/json' }
        end
      end
    end
  end
end
