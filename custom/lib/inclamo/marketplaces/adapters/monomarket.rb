# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      # monomarket (its Seller API, as described on 23.10.2026). It has no chat
      # with buyers: what they ask reaches a shop as a request of monomarket's
      # support, so the support is who writes here. The seller makes the key in
      # the cabinet, for 30, 90 or 180 days; no call names the shop or the end of
      # the key.
      #
      # The same key opens the shop's orders, returns and cancellations, and
      # nothing on monomarket's side keeps us from them. So this class knows four
      # calls, all of support requests, and no other.
      class Monomarket < Adapter
        # monomarket's documents name no address, so there is none here either:
        # the operator sets it once monomarket has told it.
        ADDRESS = 'INCLAMO_MARKETPLACE_MONOMARKET_URL'
        REQUESTS = '/v1/support-requests'
        # The most one answer holds, of requests and of messages.
        PAGE = 100
        # A page may be empty and still name the next one. So many of them in a
        # row that show nothing new lead nowhere.
        IDLE_PAGES = 2
        # What monomarket takes of each call in a minute. It does not say whether
        # it counts by the key or by the shop.
        LIMITS = { list: 60, request: 60, messages: 120, send: 30 }.freeze
        # Up to ten files of 5 MB in one call.
        UPLOAD_TIME_LIMIT = 60 # seconds

        def self.key
          'monomarket'
        end

        def self.title(_site = nil)
          'monomarket'
        end

        def self.counterpart
          :platform_support
        end

        def self.credential_fields
          [Field.new(name: 'token', secret: true, required: true, kind: :text),
           Field.new(name: 'credential_expires_on', secret: false, required: true, kind: :date)]
        end

        def self.key_days
          180
        end

        def self.time_zone
          'Europe/Kyiv'
        end

        def self.feeds(_connection)
          [Feed.new(key: 'threads', seconds: 120)]
        end

        # Within 14 days, in the cabinet only.
        def self.reopens?
          true
        end

        # That of a request without a last message (Place#turn).
        def self.turn_of(marker)
          marker.to_s[/\A\?(-?\d+)\z/, 1]&.to_i
        end

        # Links and contacts are allowed: the reader is monomarket's employee.
        # For the same reason no automatic text leaves.
        def self.rules
          Rules.new(text_limit: 1000, split: true, links: true, contacts: true, forbidden: [], replacements: {},
                    file_types: %w[image/png image/jpeg image/webp application/pdf], file_size: 5.megabytes, files_per_reply: 10,
                    files_need_text: true, automatic_texts: [])
        end

        # monomarket names a limit for each call (LIMITS), and none for an address.
        def self.requests_per_minute
          nil
        end

        def self.base_url
          Marketplaces.stand_in_url(key) || address
        end

        def self.configured?
          base_url.present?
        end

        def self.missing_setting
          "whose address (#{ADDRESS}) is not set or does not begin with https"
        end

        def self.address
          uri = URI.parse(ENV.fetch(ADDRESS, '').strip)
          uri.to_s.chomp('/') if uri.is_a?(URI::HTTPS) && uri.host.present? && [uri.userinfo, uri.query, uri.fragment].none?
        rescue URI::InvalidURIError
          nil
        end
        private_class_method :address

        # A name or a number of theirs, or nil. The database takes no NUL.
        def self.said(value)
          value.to_s.delete("\u0000").strip.presence if value.is_a?(String) || value.is_a?(Integer)
        end

        # Their times name a zone (RFC 3339); some are null. One without a zone is
        # none either, nor is the year 1 that stands for "nothing" in some systems:
        # a message is better shown at a wrong place than left out as an old one.
        def self.time_of(value)
          time = ActiveSupport::TimeZone['UTC'].iso8601(value) if value.is_a?(String) && value.match?(/(?:Z|[+-]\d\d:\d\d)\z/i)
          time if time&.to_i&.positive?
        rescue ArgumentError
          nil
        end

        def check
          page(:list, REQUESTS, limit: 1)
          Identity.new(external_account_id: nil, name: nil, expires_at: nil)
        end

        # One call and one step of a reading at a time (Place).
        def list(_feed, cursor:)
          place = Place.new(cursor)
          tickets = case place.step
                    when :open then open_page(place)
                    when :missing then missing_one(place)
                    when :closed then closed_page(place)
                    end
          threads = tickets.map { |ticket| ticket.summary(first: place.first?, turn: place.turn(ticket.id)) }
          Page.new(threads: threads, cursor: place.to_s, complete: place.done?)
        end

        # The request is asked for before its messages: one that is closed in
        # between is then found closed by the next listing, with its last words.
        def read(thread, since:)
          ticket = ticket(thread.external_id)
          history = history(thread.external_id, History.new(ticket, Ticket.last_read(thread.read_marker)))
          told = history.messages(since)
          told << ticket.closing_line(history.last_id, told.last&.written_at) if ticket.closed?
          Reading.new(messages: told, closed: ticket.closed?, buyer: Ticket::SUPPORT)
        end

        # Whether a file needs the key is not documented. It gets it where it is
        # on the API's own host, and on no other.
        def open_file(remote_file, &)
          download(remote_file, headers: own?(remote_file.ref) ? authorization : {}, &)
        end

        # A message has to have a text, so the files go with the first part of a
        # long one: if monomarket refuses them, nothing of the reply has left.
        def plan(reply)
          files = Array(reply.files)
          texts = Text.split(reply.text.to_s, self.class.rules.text_limit)
          raise Error::Refused.new('monomarket takes no file without a text', reason: :text_required) if files.any? && texts.empty?

          texts.each.with_index(1).map do |text, number|
            carried = number == 1 ? files : []
            Unit.new(kind: carried.any? ? :text_with_files : :text, text: text, files: carried)
          end
        end

        def deliver(thread, unit)
          raise Error::ThreadClosed, 'this request of monomarket is closed' if thread.closed && still_closed?(thread)

          number = ask(:send, :post, messages_of(thread.external_id), **content(unit)) do |sent|
            self.class.said(sent['id']) || raise(Error::InvalidResponse, 'monomarket did not name the message it took')
          end
          Delivery.new(external_id: number, state: :accepted, reason: nil)
        end

        private

        def open_page(place)
          tickets, after = tickets_of('OPEN', place)
          place.saw(tickets.map(&:id), after, blind: tickets.count { |ticket| ticket.last_message.nil? })
          tickets
        end

        # One that is no longer the shop's is forgotten. One monomarket cannot
        # give at the moment does not hold the others up: the next reading asks
        # for it again.
        def missing_one(place)
          ticket = ticket(place.next_missing)
          place.settle(open: !ticket.closed?)
          [ticket]
        rescue Error::NotFound
          place.settle(open: false)
          []
        rescue Error::Refused, Error::Unavailable => e
          raise unless e.http_status || e.is_a?(Error::InvalidResponse)

          place.settle(open: true)
          []
        end

        # Of the closed ones only those that were alive since the shop was
        # connected, or that do not say when they were.
        def closed_page(place)
          tickets, after = tickets_of('CLOSED', place)
          earliest = tickets.filter_map(&:touched_at).last || tickets.filter_map(&:created_at).max
          place.saw_closed(tickets.map(&:id), after, earliest, connection.started_at)
          tickets.select { |ticket| ticket.touched_at.nil? || ticket.touched_at >= connection.started_at }
        end

        # Only the first page is asked for by its status: monomarket's cursor
        # remembers it, and refuses another.
        def tickets_of(status, place)
          rows, after = page(:list, REQUESTS, **(place.after ? { cursor: place.after } : { status: status, limit: PAGE }))
          [rows.map { |row| Ticket.new(row) }.select(&:id), after]
        end

        def ticket(id)
          ask(:request, :get, path_of(id)) do |row|
            Ticket.new(row).tap do |ticket|
              raise Error::InvalidResponse, 'monomarket answered without this request' unless ticket.id == id.to_s
            end
          end
        end

        # All of them: the newest may be on the last page.
        def history(id, history)
          query = { limit: PAGE }
          loop do
            rows, after = page(:messages, messages_of(id), **query)
            history.add(rows)
            return history if after.nil? || history.idle?

            query = { cursor: after }
          end
        end

        # The request may have been opened again in the cabinet. Whatever goes
        # wrong with this question, the reply itself has not left.
        def still_closed?(thread)
          ticket(thread.external_id).closed?
        rescue Error => e
          raise e unless e.outcome_unknown?

          raise Error::Unreachable.new(e.message, http_status: e.http_status), cause: nil
        end

        def content(unit)
          message = { message: unit.text }.to_json
          return { headers: { 'content-type' => 'application/json' }, body: message } if unit.files.blank?

          form = Multipart.new.field('payload', 'application/json', message)
          unit.files.each { |file| form.file('files', file) }
          { headers: { 'content-type' => form.content_type }, body: form.to_s, time_limit: UPLOAD_TIME_LIMIT }
        end

        def path_of(id)
          # Two dots would lead to another of monomarket's methods.
          raise Error::NotFound, 'this is no number of a request of monomarket' if id.to_s.match?(/\A\.*\z/)

          "#{REQUESTS}/#{ERB::Util.url_encode(id)}"
        end

        def messages_of(id)
          "#{path_of(id)}/messages"
        end

        # The rows of a page and the cursor of the next one, or nil.
        def page(call, path, **query)
          ask(call, :get, path, query: query) do |answer|
            rows = answer['items']
            raise Error::InvalidResponse, 'monomarket answered without items' unless rows.is_a?(Array)

            [rows.grep(Hash), self.class.said(answer['next'])]
          end
        end

        # Yields what one call answers and gives what the block makes of it.
        # `call` is its name in LIMITS. X-Flow-ID is what monomarket's
        # support finds a call by, so it is named with a failure of any call that
        # may have reached them.
        def ask(call, method, path, headers: {}, **)
          flow = SecureRandom.uuid
          headers = authorization.merge('accept' => 'application/json', 'x-flow-id' => flow, **headers)
          answer = request(method, path, headers: headers, method_limit: [call, LIMITS.fetch(call)], **)
          payload = answer.json
          raise Error::InvalidResponse.new('monomarket answered in another form', http_status: answer.status) unless payload.is_a?(Hash)

          yield payload
        rescue Error => e
          raise e unless e.http_status || e.outcome_unknown?

          raise e.exception("#{e.message} (X-Flow-ID #{flow})"), cause: nil
        end

        # A key with a letter no header can carry is not one of monomarket's.
        def authorization
          token = credential('token').to_s
          raise Error::Unauthorized, 'this is not a key of monomarket' unless token.match?(/\A[\x21-\x7E]+\z/)

          { 'authorization' => "Bearer #{token}" }
        end

        # Taken off the operator's settings, it leaves the shops connected before
        # without an answer; their keys are not to blame.
        def base_url
          super || raise(Error::Unreachable, 'the address of monomarket is not set on this installation')
        end

        def own?(address)
          file, api = [address, base_url].map { |one| URI.parse(one.to_s) }
          [file.scheme, file.host, file.port] == [api.scheme, api.host, api.port]
        rescue URI::InvalidURIError
          false
        end

        def error_for(answer, right)
          error = super
          return Error::ThreadClosed.new(error.message, http_status: answer.status) if answer.status == 409
          return error unless error.is_a?(Error::Refused)

          Error::Refused.new(error.message, reason: words_of(answer), http_status: answer.status)
        end

        # What was wrong, in monomarket's words (application/problem+json).
        def words_of(answer)
          problem = answer.json
          problem.values_at('detail', 'title').filter_map { |words| self.class.said(words) }.first&.squish&.first(200) if problem.is_a?(Hash)
        rescue Error::InvalidResponse
          nil
        end
      end
    end
  end
end
