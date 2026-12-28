# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_shop_api_stubs')

# Chatwoot's own API lets a member of an inbox create a conversation with any
# additional_attributes. In a shop's inbox that must not reach another chat of
# the shop: only the conversations the helpdesk made for a TikTok conversation
# are linked to it.
RSpec.describe 'A conversation a member makes in a TikTok Shop inbox', type: :request do
  include TiktokShopApiStubs

  around { |example| with_modified_env(TiktokShopApiStubs::TIKTOK_APP_ENV) { example.run } }

  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
  let(:thread_id) { '7400000000000000001' }
  let!(:genuine) do
    Inclamo::TiktokShop::Mapping.find_or_create_conversation!(
      connection, tiktok_conversation_id: thread_id, buyer: { user_id: TiktokShopApiStubs::BUYER_ID, nickname: 'Example Buyer' }
    )
  end
  let(:made_up) do
    contact = create(:contact, account: account)
    source = create(:contact_inbox, contact: contact, inbox: connection.inbox, source_id: TiktokShopApiStubs::OTHER_BUYER_ID)
    post "/api/v1/accounts/#{account.id}/conversations",
         params: { source_id: source.source_id, inbox_id: connection.inbox_id, contact_id: contact.id, identifier: thread_id,
                   additional_attributes: { tiktok_conversation_id: thread_id, tiktok_shop_id: connection.shop_id,
                                            tiktok_buyer_user_id: TiktokShopApiStubs::OTHER_BUYER_ID } },
         headers: agent.create_new_auth_token, as: :json
    expect(response).to have_http_status(:success)
    account.conversations.find_by!(display_id: response.parsed_body['id'])
  end

  before { create(:inbox_member, inbox: connection.inbox, user: agent) }

  it "sends nothing to the shop's chat it names" do
    message = create(:message, account: account, inbox: connection.inbox, conversation: made_up, message_type: :outgoing,
                               sender: agent, content: 'Hello.')

    SendReplyJob.perform_now(message.id)

    expect(made_up.additional_attributes).to include('tiktok_conversation_id' => thread_id)
    expect(message.reload).to have_attributes(status: 'failed', external_error: include('not linked to a TikTok Shop conversation'))
    expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made
  end

  it "takes none of the buyer's messages and opens no buyer's orders" do
    expect(Inclamo::TiktokShop::Mapping.conversation_for(connection, thread_id)).to eq(genuine)
    made_up

    expect(Inclamo::TiktokShop::Mapping.conversation_for(connection, thread_id)).to eq(genuine)
    get "/api/v1/accounts/#{account.id}/inclamo/tiktok_shop/conversations/#{made_up.display_id}/panel",
        headers: agent.create_new_auth_token, as: :json
    expect(response.parsed_body).to include('state' => 'no_buyer', 'orders' => [])
    expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made
  end
end
