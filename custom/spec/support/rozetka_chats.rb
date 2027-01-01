# frozen_string_literal: true

require Rails.root.join('custom/spec/support/marketplace_calls')

# Rozetka's private chats as the specs of its adapter see them: `rozetka_chats`
# is what a shop has there, and a search answers from it as the API's pages say:
# by its message type, number and day, twenty chats a page, the latest changed
# first where it is asked so. Every id, name and number is made up, and the
# personal data an answer has beside what we need is there to be looked for.
module RozetkaChats
  ROZETKA_API = 'https://api-seller.rozetka.com.ua'
  ROZETKA_SEARCH = "#{ROZETKA_API}/messages/search".freeze
  ROZETKA_CREATE = "#{ROZETKA_API}/messages/create".freeze
  ROZETKA_COUNTS = "#{ROZETKA_API}/messages/counts".freeze
  ROZETKA_KEY = 'rozetka-key-for-specs'
  ORDER = 0
  PRODUCT = 1
  SHOP = 2
  # Of the shop's manager, as it comes with every message of the shop.
  MANAGER = { id: 39, login: 'manager-login', status: 0, fio: 'Manager Example', email: 'manager@example.com', lang: 'ua',
              seller_phones: [{ id: 394, phone_number: '+15005550199', confirmed: true }] }.freeze
  # What a search brings only when it is asked for, in Rozetka's own form.
  EXTRAS = { market_title: 'Example Shop', market: { iban: 'IBAN-for-specs' }, order: { user_phone: '+15005550155' } }.freeze
  # What of an answer nobody here has a use for.
  NOT_READ = ['manager-login', 'Manager Example', 'manager@example.com', '+15005550199', '+15005550155', 'IBAN-for-specs'].freeze

  def rozetka_chats
    @rozetka_chats ||= []
  end

  # Rozetka's clock at that time.
  def kyiv(time)
    time.in_time_zone('Europe/Kyiv').strftime('%Y-%m-%d %H:%M:%S')
  end

  # A chat with a buyer; `updated` is the time of its last message unless it is
  # given, and `changed`, where it is given, what the list goes by in its place.
  def rozetka_chat(id, messages, type: ORDER, buyer: 700, **fields)
    row = { id: id, created: messages.first&.dig(:created), updated: messages.pluck(:created).max, subject: 'Example subject',
            user: { id: buyer, has_email: true, contact_fio: "Buyer #{buyer}" }, read_market: nil, trash_market: 0, star_market: 0,
            order_id: (id + 100_000 if type == ORDER), type: type, item_id: (id + 200_000 if type == PRODUCT), user_id: buyer, messages: messages }
    row[:item] = rozetka_item(row[:item_id]) if type == PRODUCT
    row.merge(fields)
  end

  def rozetka_item(id)
    { id: id, name: 'Лампа', name_ua: 'Лампа настільна', url: "https://rozetka.com.ua/ua/#{id}/p#{id}/" }
  end

  # `sender` 3 is the buyer, 2 the shop.
  def rozetka_message(id, body, at, sender: 3, **fields)
    { id: id, chat_id: 1, body: body, created: at.is_a?(String) ? at : kyiv(at), read: nil, receiver_id: 700, sender: sender, files: [], status: 5,
      seller_id: (MANAGER[:id] if sender == 2), seller: (MANAGER if sender == 2) }.merge(fields)
  end

  def rozetka_file(id, name, **fields)
    { id: id, name: name, size: 4, chat_message_id: 5, chat_id: 1, typeName: 'IMG' }.merge(fields)
  end

  # Every search from now on, answered from `rozetka_chats` as they are then.
  def stub_rozetka_search
    stub_request(:get, ROZETKA_SEARCH).with(query: hash_including({})).to_return do |request|
      rozetka_searches << Rack::Utils.parse_query(request.uri.query)
      rozetka_success(rozetka_page(rozetka_searches.last))
    end
  end

  # What Rozetka says when it does not do what it is asked, by the names the
  # shared specs of the adapters have for it.
  def rozetka_answer(how)
    { wrong_key: rozetka_failure(5401), no_right: rozetka_failure(1010), refused: rozetka_failure(1005), throttled: { status: 429 },
      broken: { status: 500 }, nonsense: { status: 200, body: '<html>Sign in</html>' } }.fetch(how)
  end

  # Every call answered in the same way.
  def stub_rozetka(answer)
    stub_request(:any, %r{\Ahttps://api-seller\.rozetka\.com\.ua/}).to_return do |request|
      rozetka_searches << Rack::Utils.parse_query(request.uri.query) if request.uri.path == '/messages/search'
      answer
    end
  end

  def rozetka_success(content)
    { status: 200, body: { success: true, content: content }.to_json, headers: { 'Content-Type' => 'application/json' } }
  end

  # An error in Rozetka's form, which comes under the status 200.
  def rozetka_failure(code, message = 'some_error', description: 'Words of Rozetka', status: 200)
    { status: status, headers: { 'Content-Type' => 'application/json' },
      body: { success: false, errors: { message: message, code: code, description: description, details: nil } }.to_json }
  end

  def rozetka_page(asked)
    found = rozetka_found(asked)
    pages = found.each_slice(20).to_a
    shown = pages[[asked.fetch('page', 1).to_i, 1].max - 1] || []
    { chats: shown.map { |chat| rozetka_shown(chat, asked['expand'].to_s.split(',')) },
      _meta: { totalCount: found.size, pageCount: pages.size, currentPage: asked['page'].to_i, perPage: 20 } }
  end

  # Without an order those come first that were read last.
  def rozetka_found(asked)
    changed = ->(chat) { (chat[:changed] || chat[:updated]).to_s }
    found = rozetka_chats.select do |chat|
      asked['msgType'] == rozetka_list(chat) && [nil, chat[:id].to_s].include?(asked['id']) &&
        changed.call(chat)[0, 10] >= asked['updated_from'].to_s
    end
    asked['sort'] == '-updated' ? found.sort_by(&changed).reverse : found
  end

  def rozetka_list(chat)
    return 'deleted' if chat[:trash_market] == 1

    chat[:type] == ORDER ? 'orders' : 'items'
  end

  # What comes only when it is asked for.
  def rozetka_shown(chat, expand)
    chat.except(:messages, :item, :changed).merge(EXTRAS.merge(chat).slice(*expand.map(&:to_sym)))
  end

  # The queries of the searches these stubs answered, in their order.
  def rozetka_searches
    @rozetka_searches ||= []
  end
end

# A shop on Rozetka that was connected at `started_at`, on a clock that stands still.
RSpec.shared_context 'with a shop on Rozetka' do
  include ActiveSupport::Testing::TimeHelpers
  include RozetkaChats

  include_context 'with no marketplace calls counted'

  let(:now) { Time.utc(2026, 12, 28, 10, 0, 0) }
  let(:started_at) { now - 1.hour }
  let(:connection) do
    build(:inclamo_marketplace_connection, platform: 'rozetka', credentials: { 'token' => RozetkaChats::ROZETKA_KEY }, started_at: started_at)
  end
  let(:errors) { Inclamo::Marketplaces::Error }

  before { travel_to(now) }

  def rozetka(purpose = :poll)
    Inclamo::Marketplaces.adapter(connection, purpose: purpose)
  end

  # What a chat is to the adapter when it is read or written to.
  def rozetka_thread(id, subject_type: 'order', buyer_id: '700')
    Struct.new(:site, :kind, :external_id, :subject_type, :buyer_id).new('', 'chat', id.to_s, subject_type, buyer_id)
  end
end
