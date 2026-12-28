# frozen_string_literal: true

# Prom's history of messages as its documentation describes it: the calls are
# answered from `prom_messages`, with the page, the time and the dialog that
# were asked for. `date_from` leaves out its own second, the harder of the two
# ways it may be meant. Every number, name and phone is made up.
module PromHistory
  HISTORY_URL = 'https://my.prom.ua/api/v1/chat/messages_history'

  # A message as Prom answers it; `more` lays fields over it, or takes them off
  # with :none.
  def prom_message(id, at, **more)
    { id: id, room_ident: '11_500_buyer', body: "Text #{id}", date_sent: at.utc.strftime('%Y-%m-%dT%H:%M:%S'), type: 'message',
      status: 'new', is_sender: false, user_name: 'Pat Example', user_phone: '+15005550101', context_item_id: nil, context_item_type: nil,
      attachments: [] }.merge(more).reject { |_field, value| value == :none }
  end

  def prom_messages
    @prom_messages ||= []
  end

  # What was asked for, one Hash of parameters a call.
  def prom_asked
    @prom_asked ||= []
  end

  def stub_prom_history
    stub_request(:get, HISTORY_URL).with(query: hash_including({})).to_return do |request|
      query = Rack::Utils.parse_query(request.uri.query)
      prom_asked << query
      { status: 200, body: { status: 'ok', data: { messages: prom_page(query) } }.to_json }
    end
  end

  def prom_page(query)
    shown = prom_messages.select do |message|
      (query['room_ident'].nil? || message[:room_ident] == query['room_ident']) && message[:date_sent].to_s > query['date_from'].to_s
    end
    shown = shown.sort_by { |message| [message[:date_sent].to_s, message[:id].to_i] }
    shown.drop(query['offset'].to_i).first(query['limit'].to_i)
  end
end
