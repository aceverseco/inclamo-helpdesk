# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      # Epicentr (https://merchant-api.epicentrm.com.ua/swagger). It has no chat
      # with the buyer: the operators of its call centre write to the shop in the
      # comments of an order, and what the shop writes there reaches them. So an
      # order with comments is a dialog, and the other side is the operator.
      #
      # An order comes with its buyer's name, phone, email and address: none of
      # these leaves the adapter (Order).
      class Epicentr < Adapter
        # The documents have two hosts, this one in their example of a request
        # and merchant-api.epicentrm.com.ua in their samples of code, so the
        # operator of an installation can name another.
        BASE_URL = 'https://mp-api.epicentrm.com.ua'
        ADDRESS = 'INCLAMO_MARKETPLACE_EPICENTR_URL'

        # How old an order may be for its comments to be looked for. Epicentr
        # filters by days, so the oldest day is asked for whole.
        WINDOW = 60.days
        # The most orders, or comments, that are asked for at once: Epicentr
        # names no limit and may give fewer.
        PAGE = 100
        # No limit is documented for a comment either. This one is ours.
        TEXT_LIMIT = 2000

        TOKEN = /\A[\x21-\x7E]+\z/
        MAX_WORD = 255
        MAX_WORDS = 200

        def self.key
          'epicentr'
        end

        def self.title(_site = nil)
          'Epicentr'
        end

        def self.counterpart
          :platform_operator
        end

        # Tokens do not end by themselves, so no day is asked for.
        def self.credential_fields
          [Field.new(name: 'token', secret: true, required: true, kind: :text)]
        end

        def self.feeds(_connection)
          [Feed.new(key: 'orders', seconds: 300)]
        end

        # A comment has its author's number and name and does not say on whose
        # side he is.
        def self.author_roles?
          false
        end

        # The reader works at Epicentr, so links and contacts take no buyer away.
        # Greetings and the like are written for buyers and do not leave.
        def self.rules
          Rules.new(text_limit: TEXT_LIMIT, split: true, links: true, contacts: true, forbidden: [], replacements: {},
                    file_types: [], no_files: :text_only, file_size: 0, files_per_reply: 0, automatic_texts: [])
        end

        # Epicentr names no limit; this one is ours.
        def self.requests_per_minute
          60
        end

        # The token goes over https or nowhere: an address that is not one stops
        # the calls instead of being passed over in silence. Only the stand-in
        # of the end-to-end tests may be another.
        def self.base_url
          Marketplaces.stand_in_url(key) || address || BASE_URL
        end

        def self.address
          given = ENV.fetch(ADDRESS, '').strip.chomp('/').presence
          return if given.nil?

          uri = URI.parse(given)
          return given if uri.is_a?(URI::HTTPS) && uri.host.present? && [uri.userinfo, uri.query, uri.fragment].none?

          raise Error::Unreachable, "#{ADDRESS} is not an https address"
        rescue URI::InvalidURIError
          raise Error::Unreachable.new("#{ADDRESS} is not an https address"), cause: nil
        end
        private_class_method :address

        # A number or a name as the database takes it, or nil for what is neither.
        def self.word(value)
          value.to_s.delete("\u0000").squish.first(MAX_WORD).presence if value.is_a?(String) || value.is_a?(Integer)
        end

        # Any order shows that the token is good and whose it is. A shop without
        # orders is told by the first one that has comments.
        def check
          order = items(get('/v4/oms/orders', limit: 1)).first
          Identity.new(external_account_id: (Order.new(order).company if order.is_a?(Hash)), name: nil, expires_at: nil)
        end

        # Nothing tells of a new comment but the number of them on an order. So
        # each reading looks at the newest orders and at one more page of the
        # others, which take turns; Place keeps whose turn it is. The first
        # reading goes through all of them.
        def list(_feed, cursor:)
          place = Place.read(cursor)
          case place.step
          when :all then all(place)
          when :newest then newest(place)
          else older(place)
          end
        end

        # Epicentr promises no order of the comments and cannot be asked for
        # those since a time, so all of them are read each time.
        def read(thread, since:)
          rows = Comments.all { |offset| comments(thread.external_id, offset) }
          Reading.new(messages: Comment.messages(rows, since: since), closed: false, short: not_shown(thread, rows.size))
        end

        def plan(reply)
          raise Error::Refused.new('epicentr takes no files', reason: :text_only) if reply.files.present?

          Text.split(reply.text.to_s, TEXT_LIMIT).map { |text| Unit.new(kind: :text, text: text, files: []) }
        end

        # A comment made this way is answered with itself, which gives it the name
        # it will have when it is read back, and tells under whose name the shop's
        # replies stand. Without that it is known by its text.
        def deliver(thread, unit)
          answer = request(:post, "/v3/orders/#{escaped(thread.external_id)}/comments",
                           headers: headers.merge('content-type' => 'application/json'), body: { content: unit.text }.to_json)
          comment = made(answer)
          Delivery.new(external_id: comment&.id, state: :accepted, reason: nil, author_id: comment&.author_id, author_name: comment&.author_name)
        rescue Error::NotFound => e
          raise Error::Refused.new(e.message, reason: :order_not_found, http_status: e.http_status), cause: nil
        end

        private

        # --- orders ---------------------------------------------------------------

        def all(place)
          return ended if place.given_up?

          shown, following = orders(place.page, place.day)
          # Epicentr began to go round.
          following = nil if shown.any? { |order| order.id == place.first }
          cursor = following ? Place.all(following, place.day, place.first || shown.first.id) : Place.newest
          Page.new(threads: dialogs(shown, Time.current), cursor: cursor.to_s, complete: following.nil?)
        rescue Error::Refused, Error::NotFound => e
          without_page(place, e)
        rescue Error::Unavailable, Error::Timeout => e
          without_overdue(place, e)
        end

        def newest(place)
          shown, following = orders(nil, Place.today)
          cursor = following ? place.turn(following) : Place.newest
          Page.new(threads: dialogs(shown), cursor: cursor.to_s, complete: following.nil?)
        end

        def older(place)
          shown, following = orders(place.page, place.day)
          Page.new(threads: dialogs(shown), cursor: Place.newest(following, place.day).to_s, complete: true)
        rescue Error::Refused, Error::NotFound => e
          without_page(place, e)
        end

        # Epicentr does not give a page it named. One it does not find is the end
        # of the list: the documents do not say what it names on the last page. One
        # that was named some time ago may be known no longer: then the first
        # reading ends, and a later one leaves the turn to the next. But that it
        # refuses what it has only just named is an error.
        def without_page(place, error)
          raise error if place.page.nil? || (place.just_named? && error.is_a?(Error::Refused))

          ended
        end

        # A page that does not come for an hour ends the first reading. Its turn comes
        # after those before it: failing on, it would keep them waiting too.
        def without_overdue(place, error)
          raise error unless place.overdue?

          ended(problem: 'no_answer')
        end

        # The reading ends without the page it was to show. The newest orders come
        # with the next one and not here: what the first reading shows counts as the
        # shop's past, and what it has not shown is new to the later ones.
        def ended(problem: nil)
          Page.new(threads: [], cursor: Place.newest.to_s, complete: true, problem: problem)
        end

        # [orders made since that day, the newest first; what the page after them
        # is asked for by, or nil after the last one].
        def orders(page, day)
          payload = get('/v4/oms/orders', 'filter[createdAt][from]': day, 'sort[]': '-createdAt', limit: PAGE, cursor: page)
          rows = items(payload)
          following = payload['next'].presence&.to_s
          # A page may be shorter than asked for with others behind it, so only
          # what it names as the next one tells which is the last: by the
          # documents that is a cursor there too.
          following = nil if rows.empty? || [page, payload['current']].include?(following)
          [Order.of(rows), following]
        end

        # When the last comment was written is not told, and nothing says that one
        # changes the times of its order. A later reading finds that there is a new
        # one. The first cannot, and somebody may have written since the shop was
        # connected: so it gives the present, by which the engine looks into each of
        # these orders once, for a call each. What is older opens no conversation.
        def dialogs(orders, written_at = nil)
          orders.select(&:commented?).map { |order| order.summary(written_at) }
        end

        # --- comments -------------------------------------------------------------

        # The list of orders may count a comment a moment before the order shows it.
        # Were the order taken for read then, nothing would tell of that comment but
        # the next one: so the engine hears how many more were counted than when it
        # was last read. Only once: nothing says that Epicentr counts no other thing.
        def not_shown(thread, shown)
          counted = thread.seen_marker.to_i
          more = counted - thread.read_marker.to_i
          shown < counted && more.positive? && thread.failures.to_i.zero? && more
        end

        def comments(order, offset)
          payload = get("/v2/oms/orders/#{escaped(order)}/comments", offset: offset, limit: PAGE)
          [items(payload), payload['total'].is_a?(Integer) ? payload['total'] : 0]
        end

        # The comment Epicentr shows as made. "Created" and "no content" say that
        # it was also without it; any other answer leaves that open.
        def made(answer)
          row = answer.json
          comment = Comment.new(row) if row.is_a?(Hash)
          return comment if comment&.whole?

          raise Error::InvalidResponse.new('epicentr did not show the comment it made', http_status: answer.status)
        rescue Error::InvalidResponse
          raise unless [201, 204].include?(answer.status)
        end

        # --- calls ----------------------------------------------------------------

        def get(path, **query)
          payload = request(:get, path, query: query.compact, headers: headers).json
          payload.is_a?(Hash) ? payload : raise(Error::InvalidResponse, 'epicentr answered in another form')
        end

        def items(payload)
          payload['items'].is_a?(Array) ? payload['items'] : raise(Error::InvalidResponse, 'epicentr answered without a list')
        end

        def escaped(order)
          ERB::Util.url_encode(order.to_s)
        end

        # A token with a letter no header can carry is not one of Epicentr's.
        def headers
          token = credential('token').to_s
          raise Error::Unauthorized, 'this is not a token of epicentr' unless token.match?(TOKEN)

          { 'authorization' => "Bearer #{token}", 'accept' => 'application/json' }
        end

        # Epicentr's own refusals are JSON. A page in place of one is of whatever
        # stands before it, and says nothing of the token or of the order. But
        # too many calls are too many, whoever says so.
        def error_for(answer, right)
          status = answer.status
          if status < 500 && status != 429 && page?(answer)
            return Error::InvalidResponse.new("epicentr answered #{status} with a page", http_status: status)
          end

          error = super
          error.instance_of?(Error::Refused) ? Error::Refused.new(error.message, reason: words(answer), http_status: status) : error
        end

        def page?(answer)
          answer.headers['content-type'].to_s.start_with?('text/html') || answer.body.lstrip.start_with?('<')
        end

        # What Epicentr says is wrong, by the fields it names, or in general.
        def words(answer)
          said = answer.json
          return unless said.is_a?(Hash)

          wrong = said['errors'].is_a?(Hash) ? said['errors'].values.flatten.grep(String) : []
          self.class.word((wrong.presence || Array(said['message']).grep(String)).join(' '))&.first(MAX_WORDS)
        rescue Error::InvalidResponse
          nil
        end
      end
    end
  end
end
