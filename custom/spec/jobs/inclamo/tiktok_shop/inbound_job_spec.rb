# frozen_string_literal: true

require 'rails_helper'

# The job behind TikTok Shop's webhook: it waits for a send of ours still in
# flight, tries again while TikTok does not answer, and leaves to the
# reconcile job what a used up quota or a refused token keeps from it.
RSpec.describe Inclamo::TiktokShop::InboundJob do
  let(:app_env) do
    { TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs', TIKTOK_SHOP_SERVICE_ID: '7000000000000000999' }
  end
  let(:api) { 'https://open-api.tiktokglobalshop.com' }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox) }
  let(:thread_id) { '7400000000000000001' }
  let(:lookup) { %r{\A#{api}/customer_service/202601/conversations/#{thread_id}\?} }

  around { |example| with_modified_env(app_env) { example.run } }

  def notification(id, role: 'BUYER')
    { 'type' => 14, 'tts_notification_id' => "7320000#{id}", 'shop_id' => connection.shop_id, 'timestamp' => Time.current.to_i,
      'data' => { 'message_id' => id, 'conversation_id' => thread_id, 'type' => 'TEXT', 'content' => '{"content":"Hello"}',
                  'create_time' => Time.current.to_i, 'is_visible' => true, 'sender' => { 'im_user_id' => '7100000000000000001', 'role' => role } } }
  end

  def answer(code, data = nil)
    { status: 200, body: { code: code, message: 'For specs', request_id: 'req-1', data: data }.compact.to_json,
      headers: { 'Content-Type' => 'application/json' } }
  end

  it 'looks again a few seconds later at a message that may be the echo of a send in flight' do
    Inclamo::TiktokShopMessageKey.begin_send!(shop_id: connection.shop_id, tiktok_conversation_id: thread_id, chatwoot_message_id: 1)
    payload = notification('7300000000000000201', role: 'ROBOT')

    described_class.perform_now(payload)
    expect(described_class).to have_been_enqueued.with(payload, 1)

    clear_enqueued_jobs
    described_class.perform_now(payload, described_class::MAX_RECHECKS)
    expect(described_class).not_to have_been_enqueued
    expect(Message.count).to eq(0)
  end

  it 'tries again while TikTok does not answer' do
    stub_request(:get, lookup).to_return(status: 503, body: 'unavailable')

    described_class.perform_now(notification('7300000000000000101'))

    expect(described_class).to have_been_enqueued
    expect(Inclamo::TiktokShopMessageKey.count).to eq(0)
  end

  it 'leaves the message to the reconcile job when the daily quota is used up' do
    stub_request(:get, lookup).to_return(answer(45_101_004))

    expect { described_class.perform_now(notification('7300000000000000101')) }.not_to raise_error

    expect(described_class).not_to have_been_enqueued
    expect(Inclamo::TiktokShopMessageKey.count).to eq(0)
  end

  it 'does nothing on an installation without the TikTok Shop app' do
    with_modified_env(TIKTOK_SHOP_APP_KEY: nil) { described_class.perform_now(notification('7300000000000000101')) }

    expect(Inclamo::TiktokShopMessageKey.count).to eq(0)
    expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made
  end
end
