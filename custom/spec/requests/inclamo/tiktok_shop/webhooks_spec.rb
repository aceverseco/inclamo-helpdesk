# frozen_string_literal: true

require 'rails_helper'

# TikTok Shop's webhook (docs/tiktok-shop-channel.md): only a notification
# signed with the app's secret over its raw body is taken, and it is answered
# at once and processed in a job. Every id is made up.
RSpec.describe 'TikTok Shop webhook', type: :request do
  let(:app_env) do
    { TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs', TIKTOK_SHOP_SERVICE_ID: '7000000000000000999' }
  end
  let(:path) { '/inclamo/tiktok-shop/webhooks' }
  let(:body) do
    '{"type":14,"tts_notification_id":"7320000000000000001","shop_id":"7495000000000000001","timestamp":1766300000,' \
      '"data":{"content":"{\"content\":\"Where is my parcel?\"}","conversation_id":"7400000000000000001","create_time":1766300000,' \
      '"is_visible":true,"message_id":"7300000000000000101","index":"7300000000000000101","type":"TEXT",' \
      '"sender":{"im_user_id":"7100000000000000001","role":"BUYER"}}}'
  end

  around { |example| with_modified_env(app_env) { example.run } }

  def signature(raw)
    Inclamo::TiktokShop::Signature.webhook(raw_body: raw, app_key: 'app-key-for-specs', secret: 'app-secret-for-specs')
  end

  def deliver(raw, authorization)
    post path, params: raw, headers: { 'CONTENT_TYPE' => 'application/json', 'Authorization' => authorization }.compact
  end

  it 'answers a signed notification at once and queues it as TikTok sent it' do
    expect { deliver(body, signature(body)) }.to have_enqueued_job(Inclamo::TiktokShop::InboundJob).with(JSON.parse(body))
    expect(response).to have_http_status(:ok)
  end

  it 'shows a buyer message TikTok delivers twice, under two notifications, once' do
    connection = create(:inclamo_tiktok_shop_connection, :with_inbox, shop_id: '7495000000000000001')
    participants = [{ 'im_user_id' => '7100000000000000001', 'role' => 'BUYER', 'nickname' => 'Test Buyer', 'user_id' => '7000000000000000001' }]
    stub_request(:get, %r{\Ahttps://open-api\.tiktokglobalshop\.com/customer_service/202601/conversations/7400000000000000001\?})
      .to_return(status: 200, headers: { 'Content-Type' => 'application/json' },
                 body: { code: 0, message: 'Success', request_id: 'req-1',
                         data: { conversation: { id: '7400000000000000001', participants: participants } } }.to_json)
    again = body.sub('7320000000000000001', '7320000000000000002')

    perform_enqueued_jobs(only: Inclamo::TiktokShop::InboundJob) do
      deliver(body, signature(body))
      deliver(again, signature(again))
    end

    expect(Message.where(inbox_id: connection.inbox_id).pluck(:message_type, :content)).to eq([['incoming', 'Where is my parcel?']])
  end

  it 'refuses a missing or wrong signature, and one over another body, without writing or queueing anything' do
    expect do
      deliver(body, nil)
      expect(response).to have_http_status(:unauthorized)
      deliver(body, 'not-a-signature')
      expect(response).to have_http_status(:unauthorized)
      deliver(body, "Bearer #{signature(body)}")
      expect(response).to have_http_status(:unauthorized)
      deliver(body.sub('Where is my parcel?', 'Where is my order?'), signature(body))
      expect(response).to have_http_status(:unauthorized)
    end.not_to have_enqueued_job
    expect(Inclamo::TiktokShopMessageKey.count + Message.count + Conversation.count).to eq(0)
  end

  it 'refuses a signed body that is not a notification, and one too large to be one' do
    deliver('[1,2]', signature('[1,2]'))
    expect(response).to have_http_status(:bad_request)

    large = { type: 14, data: { content: 'x' * 70_000 } }.to_json
    deliver(large, signature(large))
    expect(response).to have_http_status(:payload_too_large)
    expect(Inclamo::TiktokShop::InboundJob).not_to have_been_enqueued
  end

  it 'answers 404 on an installation without the TikTok Shop app' do
    with_modified_env(TIKTOK_SHOP_APP_SECRET: nil) do
      deliver(body, signature(body))
    end

    expect(response).to have_http_status(:not_found)
    expect(Inclamo::TiktokShop::InboundJob).not_to have_been_enqueued
  end
end
