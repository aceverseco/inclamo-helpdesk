# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::ExternalChannels::SendReplyRouting do
  let(:account) { create(:account) }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
  let(:conversation) do
    Inclamo::TiktokShop::Mapping.find_or_create_conversation!(
      connection, tiktok_conversation_id: '7400000000000000001', buyer: { user_id: '7000000000000000001', nickname: 'Test Buyer' }
    )
  end
  let(:send_address) { %r{\Ahttps://open-api\.tiktokglobalshop\.com/customer_service/202606/conversations/7400000000000000001/messages\?} }

  around do |example|
    with_modified_env(TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs',
                      TIKTOK_SHOP_SERVICE_ID: '7000000000000000999', INCLAMO_E2E: nil) { example.run }
  end

  def accepted(message_id)
    { status: 200, body: { code: 0, message: 'Success', request_id: 'req-ok', data: { message_id: message_id } }.to_json,
      headers: { 'Content-Type' => 'application/json' } }
  end

  it "is in front of Chatwoot's send job" do
    expect(SendReplyJob.ancestors.index(described_class)).to be < SendReplyJob.ancestors.index(SendReplyJob)
  end

  it "sends a TikTok Shop inbox's reply to TikTok, not by email" do
    stub_request(:post, send_address).to_return(accepted('7300000000000000501'))
    message = create(:message, account: account, inbox: connection.inbox, conversation: conversation, message_type: :outgoing, content: 'Hello')
    allow(Messages::SendEmailNotificationService).to receive(:new).and_call_original

    SendReplyJob.perform_now(message.id)

    expect(Messages::SendEmailNotificationService).not_to have_received(:new)
    expect(a_request(:post, send_address)).to have_been_made.once
    expect(message.reload.source_id).to eq('7300000000000000501')
  end

  it "sends by the entry's own service, whatever the platform, and never by email" do
    service = instance_double(Inclamo::TiktokShop::SendService, perform: nil)
    send_service = class_double(Inclamo::TiktokShop::SendService, new: service)
    entry = instance_double(Inclamo::TiktokShop::ExternalChannel, send_service: send_service)
    message = create(:message, account: account, inbox: connection.inbox, conversation: conversation, message_type: :outgoing, content: 'Hello')
    allow(Inclamo::ExternalChannels).to receive(:for).and_return(entry)
    allow(Messages::SendEmailNotificationService).to receive(:new).and_call_original

    SendReplyJob.perform_now(message.id)

    expect(send_service).to have_received(:new).with(message: message)
    expect(service).to have_received(:perform).once
    expect(Messages::SendEmailNotificationService).not_to have_received(:new)
  end

  it 'leaves a message that is gone to Chatwoot' do
    expect { SendReplyJob.perform_now(0) }.to raise_error(ActiveRecord::RecordNotFound)
  end

  it "sends the AI agent's protected reply with TikTok's ROBOT role" do
    bodies = []
    stub_request(:post, send_address).to_return do |request|
      bodies << JSON.parse(request.body)
      accepted('7300000000000000502')
    end
    conversation.update!(status: :pending)
    bot = create(:agent_bot, account: account)
    message = Inclamo::Ai::ProtectedReply.new(conversation: conversation, bot: bot, content: 'Hi! I am the AI assistant of this shop.').perform

    SendReplyJob.perform_now(message.id)

    expect(bodies.sole).to include('type' => 'TEXT', 'sender_role' => 'ROBOT')
    expect(JSON.parse(bodies.sole['content'])).to eq('content' => 'Hi! I am the AI assistant of this shop.')
  end

  it "keeps Chatwoot's route for every other inbox" do
    inbox = create(:channel_api, account: account).inbox
    message = create(:message, account: account, inbox: inbox, conversation: create(:conversation, account: account, inbox: inbox),
                               message_type: :outgoing, content: 'Hello')
    service = instance_double(Messages::SendEmailNotificationService, perform: nil)
    allow(Messages::SendEmailNotificationService).to receive(:new).and_return(service)
    allow(Inclamo::TiktokShop::SendService).to receive(:new).and_call_original

    SendReplyJob.perform_now(message.id)

    expect(Messages::SendEmailNotificationService).to have_received(:new).with(message: message)
    expect(Inclamo::TiktokShop::SendService).not_to have_received(:new)
  end
end
