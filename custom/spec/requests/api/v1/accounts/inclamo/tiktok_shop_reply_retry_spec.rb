# frozen_string_literal: true

require 'rails_helper'

# A TikTok Shop reply that TikTok refused is marked failed with TikTok's
# reason, and the dashboard's Retry (Chatwoot's POST …/messages/:id/retry,
# which queues SendReplyJob again) sends it to TikTok again.
RSpec.describe 'Retry of a TikTok Shop reply' do
  let(:account) { create(:account) }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
  let(:conversation) do
    Inclamo::TiktokShop::Mapping.find_or_create_conversation!(
      connection, tiktok_conversation_id: '7400000000000000001', buyer: { user_id: '7000000000000000001', nickname: 'Test Buyer' }
    )
  end
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:send_address) { %r{\Ahttps://open-api\.tiktokglobalshop\.com/customer_service/202606/conversations/7400000000000000001/messages\?} }
  let(:json) { { 'Content-Type' => 'application/json' } }

  around do |example|
    with_modified_env(TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs',
                      TIKTOK_SHOP_SERVICE_ID: '7000000000000000999', INCLAMO_E2E: nil) { example.run }
  end

  before { create(:inbox_member, inbox: connection.inbox, user: agent) }

  it "marks a refused reply failed with TikTok's reason, and Retry sends it again" do
    stub_request(:post, send_address).to_return(
      { status: 200, body: { code: 45_101_006, message: 'You cannot send the message containing sensitive content.', request_id: 'req-1' }.to_json,
        headers: json },
      { status: 200, body: { code: 0, message: 'Success', request_id: 'req-2', data: { message_id: '7300000000000000601' } }.to_json,
        headers: json }
    )
    message = create(:message, account: account, inbox: connection.inbox, conversation: conversation, message_type: :outgoing,
                               sender: agent, content: 'Your parcel left our warehouse today.')

    SendReplyJob.perform_now(message.id)

    expect(message.reload.status).to eq('failed')
    expect(message.external_error).to include('TikTok Shop refused the reply').and include('sensitive content')
    expect(message.source_id).to be_nil

    perform_enqueued_jobs(only: SendReplyJob) do
      post "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/messages/#{message.id}/retry",
           headers: agent.create_new_auth_token, as: :json
    end

    expect(response).to have_http_status(:success)
    expect(message.reload.status).to eq('sent')
    expect(message.external_error).to be_nil
    expect(message.source_id).to eq('7300000000000000601')
    expect(a_request(:post, send_address)).to have_been_made.twice
  end

  it 'sends the reply once when Retry is pressed again before the send is over' do
    message = create(:message, account: account, inbox: connection.inbox, conversation: conversation, message_type: :outgoing,
                               sender: agent, content: 'Your parcel left our warehouse today.', status: :failed)
    headers = agent.create_new_auth_token
    allow(SendReplyJob).to receive(:perform_later)

    2.times do
      post "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/messages/#{message.id}/retry",
           headers: headers.dup, as: :json
    end

    expect(SendReplyJob).to have_received(:perform_later).with(message.id).once
  end
end
