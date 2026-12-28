# frozen_string_literal: true

require 'rails_helper'

# The reconcile job reads back from TikTok Shop what the webhook missed
# (docs/tiktok-shop-channel.md), through the webhook's own path and within
# a few calls a run. TikTok's open API is stubbed; every id and name is made up.
RSpec.describe Inclamo::TiktokShop::ReconcileJob do
  let(:app_env) do
    { TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs', TIKTOK_SHOP_SERVICE_ID: '7000000000000000999' }
  end
  let(:api) { 'https://open-api.tiktokglobalshop.com' }
  let!(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox) }
  let(:list) { %r{\A#{api}/customer_service/202309/conversations\?} }

  around { |example| with_modified_env(app_env) { example.run } }

  def ok(data)
    { status: 200, body: { code: 0, message: 'Success', request_id: 'req-1', data: data }.to_json, headers: { 'Content-Type' => 'application/json' } }
  end

  def message(id, text, at:, role: 'BUYER')
    { 'id' => id, 'index' => id, 'type' => 'TEXT', 'content' => { content: text }.to_json, 'create_time' => at.to_i, 'is_visible' => true,
      'sender' => { 'im_user_id' => '7100000000000000001', 'role' => role, 'nickname' => 'Test Buyer' } }
  end

  def conversation(thread_id, latest, buyer_id: '7000000000000000001')
    { 'id' => thread_id, 'participant_count' => 2, 'can_send_message' => true, 'unread_count' => 1, 'create_time' => 1.day.ago.to_i,
      'participants' => [{ 'im_user_id' => '7100000000000000001', 'role' => 'BUYER', 'nickname' => 'Test Buyer', 'user_id' => buyer_id },
                         { 'im_user_id' => '7100000000000000002', 'role' => 'SHOP', 'nickname' => 'Example TikTok Shop',
                           'user_id' => '7000000000000000002' }],
      'latest_message' => latest }
  end

  def stub_messages(thread_id, messages, next_page_token: '')
    stub_request(:get, %r{\A#{api}/customer_service/202309/conversations/#{thread_id}/messages\?})
      .to_return(ok('next_page_token' => next_page_token, 'messages' => messages))
  end

  # The conversations TikTok lists, a page per list; the tokens it was asked with.
  def stub_list(*pages)
    asked = []
    stub_request(:get, list).to_return do |request|
      asked << URI.decode_www_form(request.uri.query).to_h['page_token']
      number = asked.last.to_i
      ok('conversations' => pages[number] || [], 'next_page_token' => pages[number + 1] ? (number + 1).to_s : '')
    end
    asked
  end

  # `count` conversations of one message each, numbered from `from`, with
  # that message to read back.
  def conversations_of(count, from: 1)
    (from...(from + count)).map do |n|
      only = message(format('73000000000%08d', n), "Hello #{n}", at: 1.minute.ago)
      thread_id = format('74000000000000%05d', n)
      stub_messages(thread_id, [only])
      conversation(thread_id, only, buyer_id: format('70000000000%08d', n))
    end
  end

  def contents(thread_id)
    Inclamo::TiktokShop::Mapping.conversation_for(connection, thread_id)&.messages&.order(:created_at)&.pluck(:content).to_a
  end

  it 'takes the messages the webhook missed, oldest first, and a second run changes nothing' do
    newest = message('7300000000000000103', 'Third', at: 1.minute.ago)
    missed = [newest, message('7300000000000000102', 'Second', at: 2.minutes.ago), message('7300000000000000101', 'First', at: 3.minutes.ago)]
    stub_request(:get, list).to_return(ok('next_page_token' => '', 'conversations' => [conversation('7400000000000000001', newest)]))
    reading = stub_messages('7400000000000000001', missed)

    described_class.perform_now
    described_class.perform_now

    expect(contents('7400000000000000001')).to eq(%w[First Second Third])
    expect(reading).to have_been_requested.once
    expect(a_request(:get, /202601/)).not_to have_been_made
  end

  # The webhook lost the buyer's first message and brought the next one.
  it 'finds a missed message under newer ones the helpdesk has, and leaves our own sends alone' do
    key = Inclamo::TiktokShopMessageKey.begin_send!(shop_id: connection.shop_id, tiktok_conversation_id: '7400000000000000001',
                                                    chatwoot_message_id: 1)
    key.mark_sent!('7300000000000000102')
    Inclamo::TiktokShopMessageKey.claim_received(shop_id: connection.shop_id, message_id: '7300000000000000101')
    newest = message('7300000000000000103', 'Thanks!', at: 1.minute.ago)
    stub_request(:get, list).to_return(ok('next_page_token' => '', 'conversations' => [conversation('7400000000000000001', newest)]))
    stub_messages('7400000000000000001', [newest, message('7300000000000000102', 'Our reply', at: 2.minutes.ago, role: 'ROBOT'),
                                          message('7300000000000000101', 'Never shown', at: 3.minutes.ago),
                                          message('7300000000000000100', 'Missed', at: 4.minutes.ago)])

    described_class.perform_now

    expect(contents('7400000000000000001')).to eq(['Missed', 'Thanks!'])
  end

  it 'finds a missed message in a conversation whose latest message the helpdesk has' do
    latest = message('7300000000000000202', 'Are you there?', at: 1.minute.ago)
    Inclamo::TiktokShopMessageKey.claim_received(shop_id: connection.shop_id, message_id: '7300000000000000202')
    stub_list([conversation('7400000000000000001', latest)])
    stub_messages('7400000000000000001', [latest, message('7300000000000000201', 'Where is my parcel?', at: 2.minutes.ago)])

    described_class.perform_now

    expect(contents('7400000000000000001')).to eq(['Where is my parcel?'])
  end

  it 'reads a conversation again only once it has a new message, and only back to where it was read' do
    first = message('7300000000000000101', 'First', at: 3.hours.ago)
    stub_list([conversation('7400000000000000001', first)])
    reading = stub_messages('7400000000000000001', [first])
    2.times { described_class.perform_now }
    expect(reading).to have_been_requested.once
    WebMock.reset_executed_requests!

    newest = message('7300000000000000104', 'Fourth', at: 1.minute.ago)
    stub_list([conversation('7400000000000000001', newest)])
    before = Array.new(7) { |n| message("730000000000000009#{n}", 'Before', at: 4.hours.ago) }
    page = [newest, message('7300000000000000103', 'Third', at: 1.hour.ago), first, *before]
    reading = stub_messages('7400000000000000001', page, next_page_token: 'more')
    described_class.perform_now

    expect(reading).to have_been_requested.once
    expect(contents('7400000000000000001')).to eq(%w[First Third Fourth])
  end

  it 'reads the conversations beyond the first page of the list' do
    pages = [conversations_of(20), conversations_of(3, from: 21)]
    asked = stub_list(*pages)

    described_class.perform_now

    expect(asked).to eq([nil, '1'])
    expect(contents('7400000000000000023')).to eq(['Hello 23'])
    expect(Message.where(inbox_id: connection.inbox_id).count).to eq(23)
  end

  it 'reads no page of the list after one without an active conversation, and no more than its bound' do
    quiet = [conversation('7400000000000000003', message('7300000000000000301', 'Old', at: 2.days.ago))]
    expect(stub_list(quiet, quiet).tap { described_class.perform_now }).to eq([nil])

    active = conversations_of(1)
    asked = stub_list(*Array.new(Inclamo::TiktokShop::Inbound::Sync::LIST_PAGES + 2) { active })
    described_class.perform_now
    expect(asked.size).to eq(Inclamo::TiktokShop::Inbound::Sync::LIST_PAGES)
  end

  it 'reads a conversation back a bounded number of pages, and does not start over in the next run' do
    newest = message('7300000000000000999', 'Hello', at: 1.minute.ago)
    stub_list([conversation('7400000000000000001', newest)])
    reading = stub_messages('7400000000000000001', [newest], next_page_token: 'more')

    2.times { described_class.perform_now }

    expect(reading).to have_been_requested.times(Inclamo::TiktokShop::Inbound::Sync::MESSAGE_PAGES)
  end

  it 'stops at a message held for a send of ours in flight, and takes it and the newer ones on the next run' do
    key = Inclamo::TiktokShopMessageKey.begin_send!(shop_id: connection.shop_id, tiktok_conversation_id: '7400000000000000001',
                                                    chatwoot_message_id: 1)
    first = message('7300000000000000101', 'Hello', at: 3.minutes.ago)
    person = message('7300000000000000102', 'Sam from the shop here.', at: 2.minutes.ago, role: 'CUSTOMER_SERVICE')
    buyer = message('7300000000000000103', 'Buyer again', at: 1.minute.ago)
    stub_request(:get, list).to_return(ok('next_page_token' => '', 'conversations' => [conversation('7400000000000000001', buyer)]))
    stub_messages('7400000000000000001', [buyer, person, first])

    described_class.perform_now

    expect(contents('7400000000000000001')).to eq(['Hello'])

    key.mark_sent!('7300000000000000199')
    described_class.perform_now

    expect(contents('7400000000000000001')).to eq(['Hello', 'Sam from the shop here.', 'Buyer again'])
  end

  it 'reads no conversation without a message within the last day' do
    stub_list([conversation('7400000000000000003', message('7300000000000000301', 'Old', at: 2.days.ago))])

    described_class.perform_now

    expect(a_request(:get, %r{/messages\?})).not_to have_been_made
  end

  it 'makes no more calls in a run than its budget, and the next run reads the conversations it had none left for' do
    budget = Inclamo::TiktokShop::Inbound::Sync::CALLS
    pages = [conversations_of(20), conversations_of(20, from: 21)]
    stub_list(*pages)
    # The helpdesk has the message of the first one: the others are read before it.
    Inclamo::TiktokShopMessageKey.claim_received(shop_id: connection.shop_id, message_id: '7300000000000000001')

    described_class.perform_now

    expect(a_request(:get, %r{\A#{api}/})).to have_been_made.times(budget)
    expect(Message.where(inbox_id: connection.inbox_id).count).to eq(budget - 2)
    expect(a_request(:get, %r{/conversations/7400000000000000001/messages\?})).not_to have_been_made

    described_class.perform_now

    expect(Message.where(inbox_id: connection.inbox_id).count).to eq(39)
    expect(a_request(:get, %r{/conversations/7400000000000000001/messages\?})).to have_been_made.once
  end

  it 'reads the other conversations and shops when one conversation cannot be taken, for whatever reason' do
    other = create(:inclamo_tiktok_shop_connection, :with_inbox)
    stub_list(conversations_of(2))
    allow(Inclamo::TiktokShop::Mapping).to receive(:find_or_create_conversation!).and_wrap_original do |original, *arguments, **options|
      raise ActiveRecord::RecordInvalid if options[:tiktok_conversation_id] == '7400000000000000001'

      original.call(*arguments, **options)
    end

    expect { described_class.perform_now }.not_to raise_error

    expect(Message.where(inbox_id: [connection.inbox_id, other.inbox_id]).pluck(:content)).to eq(['Hello 2', 'Hello 2'])
  end

  it 'leaves a shop for the next run when its daily quota is used up' do
    stub_request(:get, list).to_return(status: 200, body: { code: 45_101_004, message: 'Quota', request_id: 'req-9' }.to_json,
                                       headers: { 'Content-Type' => 'application/json' })

    expect { described_class.perform_now }.not_to raise_error
    expect(Message.count).to eq(0)
  end

  it 'calls TikTok for no shop that is not connected, nor without the TikTok Shop app' do
    with_modified_env(TIKTOK_SHOP_APP_SECRET: nil) { described_class.perform_now }
    connection.disconnect!
    described_class.perform_now

    expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made
  end
end
