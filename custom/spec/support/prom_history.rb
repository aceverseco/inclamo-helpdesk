# frozen_string_literal: true

# Prom's history of messages as its documentation describes it: the calls are
# answered from `prom_messages`, with the site, the page, the time and the dialog
# that were asked for. No answer names the site. `date_from` leaves out its own
# second, the harder of the two ways it may be meant. Every number, name and phone
# is made up.
module PromHistory
  HISTORY_URL = 'https://my.prom.ua/api/v1/chat/messages_history'
  ROOMS_URL = 'https://my.prom.ua/api/v1/chat/rooms'

  # A message as Prom answers it; `more` lays fields over it, or takes them off
  # with :none. `project` is the site it is on, which the answer does not say.
  def prom_message(id, at, **more)
    { id: id, room_ident: '11_500_buyer', body: "Text #{id}", date_sent: at.utc.strftime('%Y-%m-%dT%H:%M:%S'), type: 'message',
      status: 'new', is_sender: false, user_name: 'Pat Example', user_phone: '+15005550101', context_item_id: nil, context_item_type: nil,
      attachments: [] }.merge(more).reject { |_field, value| value == :none }
  end

  def prom_messages
    @prom_messages ||= []
  end

  # What Prom answers in place of the messages of a site: { 'biglua' => { status: 500 } }.
  def prom_refusals
    @prom_refusals ||= {}
  end

  # The same for some of the calls: the block answers nil for the others. Without
  # a block Prom gives everything again.
  def prom_refuses(&block)
    @prom_refuses = block
  end

  # What was asked for, one Hash of parameters a call.
  def prom_asked
    @prom_asked ||= []
  end

  def stub_prom_history
    stub_request(:get, HISTORY_URL).with(query: hash_including({})).to_return do |request|
      query = Rack::Utils.parse_query(request.uri.query)
      prom_asked << query
      refusal = prom_refusals[query['project']] || @prom_refuses&.call(query)
      refusal || { status: 200, body: { status: 'ok', data: { messages: prom_page(query) } }.to_json }
    end
  end

  # The check of a key: the names of the dialogs it opens, or `answer` in place of
  # them.
  def stub_prom_check(*names, answer: nil)
    rooms = names.map { |name| { ident: name, date_sent: '2026-12-28T09:00:00' } }
    stub_request(:get, ROOMS_URL).with(query: hash_including({}))
                                 .to_return(answer || { status: 200, body: { status: 'ok', data: { rooms: rooms } }.to_json })
  end

  def prom_page(query)
    shown = prom_messages.select { |message| message.fetch(:project, 'promua') == query.fetch('project', 'promua') }
    shown.select! do |message|
      (query['room_ident'].nil? || message[:room_ident] == query['room_ident']) && message[:date_sent].to_s > query['date_from'].to_s
    end
    shown = shown.sort_by { |message| [message[:date_sent].to_s, message[:id].to_i] }
    shown.drop(query['offset'].to_i).first(query['limit'].to_i).map { |message| message.except(:project) }
  end

  # Corrects a message there, as somebody does on the site.
  def prom_correct(id, body, at: Time.current)
    prom_messages.find { |message| message[:id] == id }.merge!(body: body, date_edited: at.utc.strftime('%Y-%m-%dT%H:%M:%S'))
  end
end

# A shop on Prom that was connected a day ago, on a quiet day of its own: `poll`
# is one reading of both its sites. Its number is 500.
RSpec.shared_context 'with a shop on Prom' do
  include_context 'with no marketplace calls counted'
  include PromHistory

  let(:shop) { create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, started_at: 1.day.ago, connected_at: 1.day.ago) }

  before do
    travel_to(Time.utc(2026, 12, 28, 10, 0, 0))
    stub_prom_history
    shop
  end

  def poll
    Inclamo::Marketplaces::Poll.call(shop.id, shop.feeds.ids, Time.current)
  end

  def poll_again
    travel(30.seconds)
    poll
  end

  def dialog(id = '11_500_buyer', site: 'prom')
    shop.threads.find_by(external_id: id, site: site)
  end

  def texts(id = '11_500_buyer', site: 'prom')
    Message.unscoped.where(conversation_id: dialog(id, site: site)&.conversation_id).order(:created_at, :id).pluck(:content)
  end

  # What was asked for one dialog alone.
  def calls
    prom_asked.count { |query| query.key?('room_ident') }
  end
end
