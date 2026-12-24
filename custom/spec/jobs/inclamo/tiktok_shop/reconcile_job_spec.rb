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

  it 'stops at a message it knows, and leaves our own sends alone' do
    key = Inclamo::TiktokShopMessageKey.begin_send!(shop_id: connection.shop_id, tiktok_conversation_id: '7400000000000000001',
                                                    chatwoot_message_id: 1)
    key.mark_sent!('7300000000000000102')
    Inclamo::TiktokShopMessageKey.claim_received(shop_id: connection.shop_id, message_id: '7300000000000000101')
    newest = message('7300000000000000103', 'Thanks!', at: 1.minute.ago)
    stub_request(:get, list).to_return(ok('next_page_token' => '', 'conversations' => [conversation('7400000000000000001', newest)]))
    stub_messages('7400000000000000001', [newest, message('7300000000000000102', 'Our reply', at: 2.minutes.ago, role: 'ROBOT'),
                                          message('7300000000000000101', 'Never shown', at: 3.minutes.ago),
                                          message('7300000000000000100', 'Older still', at: 4.minutes.ago)])

    described_class.perform_now

    expect(contents('7400000000000000001')).to eq(['Thanks!'])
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

  it 'reads only conversations whose latest message is recent and unknown' do
    Inclamo::TiktokShopMessageKey.claim_received(shop_id: connection.shop_id, message_id: '7300000000000000201')
    stub_request(:get, list).to_return(ok('next_page_token' => '', 'conversations' => [
                                            conversation('7400000000000000002', message('7300000000000000201', 'Known', at: 1.minute.ago)),
                                            conversation('7400000000000000003', message('7300000000000000301', 'Old', at: 2.days.ago))
                                          ]))

    described_class.perform_now

    expect(a_request(:get, %r{/messages\?})).not_to have_been_made
  end

  it 'makes no more calls in a run than its budget' do
    conversations = (1..15).map do |n|
      conversation(format('74000000000000%05d', n), message(format('73000000000%08d', n), 'Hello', at: 1.minute.ago),
                   buyer_id: format('70000000000%08d', n))
    end
    stub_request(:get, list).to_return(ok('next_page_token' => '', 'conversations' => conversations))
    stub_request(:get, %r{/messages\?}).to_return(ok('next_page_token' => '', 'messages' => []))

    described_class.perform_now

    expect(a_request(:get, %r{\A#{api}/})).to have_been_made.times(Inclamo::TiktokShop::Inbound::Sync::CALLS)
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
