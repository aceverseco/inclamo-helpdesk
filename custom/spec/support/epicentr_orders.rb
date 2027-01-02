# frozen_string_literal: true

# Epicentr's orders and their comments as its specification describes them: the
# calls are answered from `epicentr_orders`, with the days, the order and the
# page that were asked for. Every number, name, phone and address is made up.
module EpicentrOrders
  HOST = 'https://mp-api.epicentrm.com.ua'
  ORDERS_URL = "#{HOST}/v4/oms/orders".freeze
  ANY_URL = /\A#{Regexp.escape(HOST)}/
  COMMENTS_URL = %r{\A#{Regexp.escape(HOST)}/v2/oms/orders/([^/]+)/comments}
  COMPANY = '1e0ca935-a61d-41bc-9bd3-8c2833b72f6d'
  # What of an order nobody may find in the helpdesk.
  BUYERS = %w[Pat Example Middlename +15005550101 pat@example.test Kyivska Robin Receiver +15005550102 Payer 12345678].freeze

  # What Epicentr's documents leave open:
  #   page       the most items one answer holds, whatever was asked for;
  #   last_next  what `next` is on the last page. By the documents a string,
  #              always: the :same page, the :first one, or the cursor of an
  #              :empty page behind it, which names one more, and so on without
  #              an end, or of one that is :gone. Or else nil or :missing.
  def epicentr_settings
    @epicentr_settings ||= { page: 100, last_next: :same }
  end

  def epicentr_orders
    @epicentr_orders ||= []
  end

  # What was asked for, one Hash of parameters a call.
  def epicentr_asked
    @epicentr_asked ||= []
  end

  def epicentr_id(number)
    format('dec9761c-9ed0-403f-a01a-%012d', number)
  end

  # An order as the list has it; `comments` are kept beside it.
  def epicentr_order(number, made_at, comments: [], **more)
    { id: epicentr_id(number), externalId: nil, companyId: COMPANY, customerId: '6d9244a1-3c41-4568-acf9-144ebf634705', assignee: nil,
      comment: 'Call Pat after six', number: (1_000_000_000 + number).to_s, createdAt: epicentr_time(made_at), updatedAt: nil,
      statusCode: 'confirmed', subtotal: 1201.5, items: [],
      address: { firstName: 'Pat', lastName: 'Example', patronymic: 'Middlename', email: 'pat@example.test', phone: '+15005550101',
                 isAlternateRecipient: true, recipient: { firstName: 'Robin', lastName: 'Receiver', phone: '+15005550102' }, payerName: 'Payer Ltd',
                 govNumber: '12345678', shipment: { street: 'Kyivska' } } }.merge(more, comments: comments)
  end

  def epicentr_comment(text, at, **more)
    { content: text, firstName: 'Olena', lastName: 'Operator', avatar: 'https://example.test/olena.jpg', userId: '42', createdAt: epicentr_time(at) }
      .merge(more)
  end

  # The engine's row of an order, as far as the adapter looks at it: how many
  # comments were counted, how many when it was last read, and how many tries
  # since have failed.
  def epicentr_thread(seen: nil, read: nil, failures: 0)
    Struct.new(:site, :kind, :external_id, :seen_marker, :read_marker, :failures)
          .new('', 'order_comments', epicentr_id(1), seen, read, failures)
  end

  def epicentr_time(time)
    time.utc.strftime('%Y-%m-%dT%H:%M:%S+00:00')
  end

  def stub_epicentr
    stub_request(:get, ORDERS_URL).with(query: hash_including({})).to_return do |request|
      next { status: 404, body: { code: 404, message: 'entity.not_found' }.to_json } if request.uri.query.include?('cursor=gone')

      epicentr_answer(request) { |query| epicentr_page(query) }
    end
    stub_request(:get, COMMENTS_URL).to_return do |request|
      order = epicentr_orders.find { |one| one[:id] == request.uri.path[%r{orders/([^/]+)}, 1] }
      next { status: 404, body: { code: 404, message: 'entity.not_found' }.to_json } unless order

      epicentr_answer(request) { |query| { total: order[:comments].size, items: epicentr_told(order, query) } }
    end
  end

  # What Epicentr does with every next call.
  def epicentr_refuses(how)
    answer = { wrong_key: { status: 401, body: { code: 401, message: 'Unauthorized' }.to_json },
               no_right: { status: 403, body: { code: 403, message: 'Access denied.' }.to_json },
               throttled: { status: 429, headers: { 'Retry-After' => '30' } }, broken: { status: 500, body: '<html>Internal Server Error</html>' },
               nonsense: { status: 200, body: '<html>Sign in</html>' } }[how]
    stub = stub_request(:any, ANY_URL)
    answer ? stub.to_return(answer) : stub.to_timeout
  end

  private

  def epicentr_answer(request)
    query = Rack::Utils.parse_query(request.uri.query)
    epicentr_asked << query
    { status: 200, body: yield(query).to_json }
  end

  def epicentr_told(order, query)
    order[:comments].drop(query['offset'].to_i).first([query['limit'].to_i, epicentr_settings[:page]].min)
  end

  # The orders asked for from a cursor on, the newest first. A cursor is the
  # order the page begins behind, as in a list paged by keys.
  def epicentr_found(query)
    from, behind = query.values_at('filter[createdAt][from]', 'cursor')
    found = epicentr_orders.select { |order| order[:createdAt] >= from.to_s }.sort_by { |order| epicentr_cursor(order) }.reverse
    behind && behind != 'first' ? found.drop_while { |order| epicentr_cursor(order) >= behind } : found
  end

  def epicentr_page(query)
    behind = query['cursor']
    found = epicentr_found(query)
    shown = found.first([query['limit'].to_i, epicentr_settings[:page]].min)
    { current: behind || 'first', prev: nil, last: 'last', limit: query['limit'].to_i, **epicentr_next(shown, found, behind),
      items: shown.map { |order| order.except(:comments).merge({ commentsCount: order[:comments].size }, order.slice(:commentsCount)) } }
  end

  def epicentr_next(shown, found, behind)
    return { next: epicentr_cursor(shown.last) } if shown.size < found.size

    named = { same: behind || 'first', first: 'first', gone: 'gone', empty: shown.any? ? epicentr_cursor(shown.last) : behind.to_s.chop }
    epicentr_settings[:last_next] == :missing ? {} : { next: named[epicentr_settings[:last_next]] }
  end

  def epicentr_cursor(order)
    "#{order[:createdAt]} #{order[:id]}"
  end
end
