# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::TiktokShop::SendReplyRouting do
  let(:account) { create(:account) }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }

  it "is in front of Chatwoot's send job" do
    expect(SendReplyJob.ancestors.index(described_class)).to be < SendReplyJob.ancestors.index(SendReplyJob)
  end

  it "does not send a TikTok Shop inbox's reply by email" do
    conversation = Inclamo::TiktokShop::Mapping.find_or_create_conversation!(
      connection, tiktok_conversation_id: '7400000000000000001', buyer: { user_id: '7000000000000000001', nickname: 'Test Buyer' }
    )
    message = create(:message, account: account, inbox: connection.inbox, conversation: conversation, message_type: :outgoing, content: 'Hello')
    allow(Messages::SendEmailNotificationService).to receive(:new).and_call_original

    SendReplyJob.perform_now(message.id)

    expect(Messages::SendEmailNotificationService).not_to have_received(:new)
  end

  it "keeps Chatwoot's route for every other inbox" do
    inbox = create(:channel_api, account: account).inbox
    message = create(:message, account: account, inbox: inbox, conversation: create(:conversation, account: account, inbox: inbox),
                               message_type: :outgoing, content: 'Hello')
    service = instance_double(Messages::SendEmailNotificationService, perform: nil)
    allow(Messages::SendEmailNotificationService).to receive(:new).and_return(service)

    SendReplyJob.perform_now(message.id)

    expect(Messages::SendEmailNotificationService).to have_received(:new).with(message: message)
  end
end
