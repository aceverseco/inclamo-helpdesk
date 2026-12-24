# frozen_string_literal: true

require 'rails_helper'

# The job behind TikTok Shop's webhook: it waits for a send of ours still in
# flight, tries again while TikTok does not answer, and an hour later what a
# used up quota or a refused token keeps from it. No failure leaves the job,
# so Sidekiq never logs the notification it carries.
RSpec.describe Inclamo::TiktokShop::InboundJob do
  let(:app_env) do
    { TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs', TIKTOK_SHOP_SERVICE_ID: '7000000000000000999' }
  end
  let(:api) { 'https://open-api.tiktokglobalshop.com' }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox) }
  let(:thread_id) { '7400000000000000001' }
  let(:lookup) { %r{\A#{api}/customer_service/202601/conversations/#{thread_id}\?} }

  around { |example| with_modified_env(app_env) { example.run } }

  def notification(id, role: 'BUYER', text: 'Hello')
    { 'type' => 14, 'tts_notification_id' => "7320000#{id}", 'shop_id' => connection.shop_id, 'timestamp' => Time.current.to_i,
      'data' => { 'message_id' => id, 'conversation_id' => thread_id, 'type' => 'TEXT', 'content' => { content: text }.to_json,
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

  # The reconcile job would not find the first message again once the second
  # one is taken: it reads a conversation back up to the first known message.
  it 'tries again an hour later when the daily quota is used up, so no message of the conversation is lost' do
    first = notification('7300000000000000101', text: 'First')
    stub_request(:get, lookup).to_return(answer(45_101_004)).then
                              .to_return(answer(0, 'conversation' => { 'id' => thread_id, 'participants' => [
                                                   { 'role' => 'BUYER', 'user_id' => '7000000000000000001', 'im_user_id' => '7100000000000000001',
                                                     'nickname' => 'Test Buyer' }
                                                 ] }))

    expect { described_class.perform_now(first) }.not_to raise_error

    retry_job = enqueued_jobs.select { |job| job[:job] == described_class }.sole
    expect(retry_job[:at]).to be_within(10.minutes.to_i).of(1.hour.from_now.to_f)
    expect(Inclamo::TiktokShopMessageKey.count).to eq(0)

    clear_enqueued_jobs
    described_class.perform_now(notification('7300000000000000102', text: 'Second'))
    described_class.perform_now(first)

    conversation = Inclamo::TiktokShop::Mapping.conversation_for(connection, thread_id)
    expect(conversation.messages.order(:created_at, :id).pluck(:content)).to contain_exactly('First', 'Second')
  end

  it 'never lets a failure out to Sidekiq, and logs only its class once the attempts are used up' do
    allow(Inclamo::TiktokShop::Inbound).to receive(:notification).and_raise(ArgumentError, 'Content: My address is 1 Example Road')
    allow(Rails.logger).to receive(:warn).and_call_original
    payload = notification('7300000000000000101', text: 'My address is 1 Example Road')

    expect { described_class.perform_now(payload) }.not_to raise_error
    expect(described_class).to have_been_enqueued.with(payload)

    last = described_class.new(payload)
    # As ActiveJob counts the attempts of one retry_on: four have failed.
    last.executions = 4
    last.exception_executions = { '[StandardError]' => 4 }
    expect { last.perform_now }.not_to raise_error

    expect(Rails.logger).to have_received(:warn).with('[inclamo tiktok shop] notification not taken after 5 attempts: ArgumentError')
    expect(Rails.logger).not_to have_received(:warn).with(/Example Road/)
  end

  it 'does nothing on an installation without the TikTok Shop app' do
    with_modified_env(TIKTOK_SHOP_APP_KEY: nil) { described_class.perform_now(notification('7300000000000000101')) }

    expect(Inclamo::TiktokShopMessageKey.count).to eq(0)
    expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made
  end
end
