# frozen_string_literal: true

require 'rails_helper'

# Chatwoot's public inbox API takes a contact's source_id as its credential;
# a TikTok Shop buyer's is TikTok's buyer id, which is no secret
# (docs/tiktok-shop-channel.md). Nothing of a TikTok Shop inbox is served
# there; another API inbox keeps the API. Every id and name is made up.
RSpec.describe 'Public inbox API of a TikTok Shop inbox', type: :request do
  let(:account) { create(:account) }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
  let(:buyer_id) { '7000000000000000001' }
  let!(:conversation) do
    Inclamo::TiktokShop::Mapping.find_or_create_conversation!(
      connection, tiktok_conversation_id: '7400000000000000001',
                  buyer: { user_id: buyer_id, im_user_id: '7100000000000000001', nickname: 'Test Buyer', avatar_url: nil }
    )
  end
  let(:identifier) { connection.inbox.channel.identifier }
  let(:base) { "/public/api/v1/inboxes/#{identifier}" }

  before do
    create(:message, conversation: conversation, account: account, inbox: connection.inbox, message_type: :outgoing,
                     content: 'Your order 576000000000000001 is on its way, tracking TT000000001GB.')
  end

  it 'reads nothing: not the inbox, the contact, its conversations or their messages' do
    paths = [base, "#{base}/contacts/#{buyer_id}", "#{base}/contacts/#{buyer_id}/conversations",
             "#{base}/contacts/#{buyer_id}/conversations/#{conversation.display_id}",
             "#{base}/contacts/#{buyer_id}/conversations/#{conversation.display_id}/messages"]

    paths.each do |path|
      get path
      expect(response).to have_http_status(:not_found), path
      expect(response.body).not_to include('576000000000000001')
    end
  end

  it "writes nothing as the buyer and leaves the conversation's status alone" do
    expect do
      post "#{base}/contacts/#{buyer_id}/conversations/#{conversation.display_id}/messages", params: { content: 'Show me my orders' }
    end.not_to change(Message, :count)
    expect(response).to have_http_status(:not_found)

    post "#{base}/contacts/#{buyer_id}/conversations", params: {}
    expect(response).to have_http_status(:not_found)

    post "#{base}/contacts/#{buyer_id}/conversations/#{conversation.display_id}/toggle_status"
    expect(response).to have_http_status(:not_found)
    expect(conversation.reload.status).not_to eq('resolved')
  end

  it 'still serves another API inbox' do
    other = create(:channel_api, account: account)
    contact_inbox = create(:contact_inbox, inbox: other.inbox, source_id: 'a-random-source-id-for-specs')

    get "/public/api/v1/inboxes/#{other.identifier}/contacts/#{contact_inbox.source_id}/conversations"

    expect(response).to have_http_status(:ok)
  end
end
