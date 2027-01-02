# frozen_string_literal: true

# monomarket's support requests as its Seller API describes them, for the specs
# of its adapter: every call is answered from `tickets`, with the page, the
# status and the cursor that were asked for. Every number, name and key is made
# up, and so is the address, which monomarket's documents do not name.
module MonomarketRequests
  ADDRESS = 'https://seller-api.monomarket.example'
  CALLS = { list: %r{\A/v1/support-requests\z}, request: %r{\A/v1/support-requests/([^/]+)\z},
            messages: %r{\A/v1/support-requests/([^/]+)/messages\z} }.freeze

  # The requests of the shop, the newest first, as the list gives them.
  def tickets
    @tickets ||= []
  end

  # What was asked for: { call:, id:, method:, query:, headers:, body: }.
  def asked
    @asked ||= []
  end

  # The answers in place of the usual ones, the first of a call first: a Hash
  # for to_return, or an error to raise.
  def next_answers
    @next_answers ||= Hash.new { |all, call| all[call] = [] }
  end

  # A request as the list and the call for one give it; `messages` are its own.
  def ticket(id, messages: [], status: 'OPEN', **more)
    { id: id, title: "Замовлення #{id}", status: status, topicId: nil, subtopicId: nil, initiator: 'SUPPORT',
      context: { orderNumber: nil, merchantOrderNumber: nil, productId: nil }, createdAt: '2026-12-28T12:00:00+02:00',
      messages: messages }.merge(more)
  end

  # `at` is a Time, or nil where monomarket does not tell it.
  def message(id, at = nil, **more)
    { id: id.to_s, sender: 'SUPPORT', authorName: 'Підтримка мономаркету', text: "Text #{id}", attachments: [], isReopeningMessage: false,
      createdAt: at&.in_time_zone('Europe/Kyiv')&.iso8601 }.merge(more)
  end

  def problem(status, detail = nil, headers: {})
    { status: status, headers: { 'Content-Type' => 'application/problem+json' }.merge(headers),
      body: { type: 'about:blank', title: 'In the words of monomarket', status: status, detail: detail }.compact.to_json }
  end

  def stub_monomarket
    stub_request(:any, /\A#{Regexp.escape(ADDRESS)}/o).to_return do |request|
      path = request.uri.path
      call, id = CALLS.filter_map { |name, pattern| [name, Regexp.last_match(1)] if path =~ pattern }.first
      raise "monomarket was asked for #{path}" unless call

      call = :send if request.method == :post
      query = Rack::Utils.parse_query(request.uri.query)
      (@asked ||= []) << { call: call, id: id, method: request.method, query: query, headers: request.headers, body: request.body }
      given = next_answers[call].shift
      raise given if given.is_a?(Class)

      next given if given
      next problem(409) if call == :send && ticket_of(id)&.fetch(:status) == 'CLOSED'

      answer = answer_to(call, id, query, request.body)
      ticket_of(id)[:messages] << answer if call == :send && ticket_of(id)
      { status: call == :send ? 201 : 200, body: answer.to_json }
    end
  end

  def calls
    asked.pluck(:call)
  end

  private

  def answer_to(call, id, query, body)
    case call
    when :list then page_of(query) { |status| tickets.select { |one| one[:status] == (status || one[:status]) }.map { |one| row_of(one) } }
    when :request then row_of(held(id))
    when :messages then page_of(query) { held(id)[:messages] }
    when :send
      sent = @asked.count { |one| one[:call] == :send }
      message("sent-#{sent}", Time.current, sender: 'MERCHANT', authorName: 'Seller API', text: text_of(body))
    end
  end

  # The text of a message that was sent, alone or along with files.
  def text_of(body)
    JSON.parse(body.b[/\{"message":.*?\}(?=\r\n|\z)/mn].force_encoding('UTF-8'))['message']
  end

  def ticket_of(id)
    tickets.find { |one| one[:id] == id }
  end

  def held(id)
    ticket_of(id) || raise("no request #{id}")
  end

  # The last message by its number, those that were sent after the others, unless
  # the request says otherwise.
  def row_of(ticket)
    last = ticket[:messages].max_by { |one| [one[:id].to_s.start_with?('sent') ? 1 : 0, one[:id].to_s.delete('^0-9').to_i] }
    { lastMessage: last&.slice(:id, :sender, :text, :createdAt) }.compact.merge(ticket.except(:messages))
  end

  # The cursor remembers the status, the size and the place.
  def page_of(query)
    status, limit, offset = query['cursor'] ? JSON.parse(Base64.urlsafe_decode64(query['cursor'])) : [query['status'], (query['limit'] || 20).to_i, 0]
    rows = yield(status)
    cursor = ->(place) { Base64.urlsafe_encode64([status, limit, place].to_json) }
    { items: rows.drop(offset).first(limit), self: cursor.call(offset), next: (cursor.call(offset + limit) if rows.size > offset + limit) }.compact
  end
end
