# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

# The TikTok Shop channel's addresses (docs/tiktok-shop-channel.md,
# docs/ai-connector.md §5.5): each one is drawn and reaches its controller,
# which answers 501 until it is built, after the checks every call of its
# kind makes.
RSpec.describe 'TikTok Shop routes', type: :request do
  include AiServiceStubs

  let(:account) { create(:account) }
  let!(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
  let(:tiktok_conversation) do
    Inclamo::TiktokShop::Mapping.find_or_create_conversation!(
      connection, tiktok_conversation_id: '7400000000000000001', buyer: { user_id: '7000000000000000001', nickname: 'Test Buyer' }
    )
  end
  let(:website) { create(:channel_widget, account: account).inbox }
  let(:other_conversation) { create(:conversation, account: account, inbox: website) }
  let(:base) { "/api/v1/accounts/#{account.id}/inclamo" }

  def not_implemented?
    response.status == 501 && response.parsed_body == { 'error' => 'not_implemented' }
  end

  describe "TikTok's calls" do
    it 'reaches the webhook and the callback' do
      # Without the TikTok Shop app's settings the webhook says so
      # (custom/spec/requests/inclamo/tiktok_shop/webhooks_spec.rb).
      post '/inclamo/tiktok-shop/webhooks', params: '{"type":14}', headers: { 'CONTENT_TYPE' => 'application/json' }
      expect(response.parsed_body).to eq('error' => 'not_configured')

      # The callback's own page: this installation has no TikTok Shop app.
      get '/inclamo/tiktok-shop/callback', params: { code: 'code-for-specs', state: 'state-for-specs' }
      expect(response).to have_http_status(:not_found)
      expect(response.body).to include('TikTok Shop is not set up on this installation.')
    end
  end

  describe 'the connections' do
    it 'lets every member list them and only administrators connect and disconnect' do
      get "#{base}/tiktok_shop/connections", headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)

      post "#{base}/tiktok_shop/connections/connect", headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:forbidden)
      delete "#{base}/tiktok_shop/connections/#{connection.id}", headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:forbidden)

      post "#{base}/tiktok_shop/connections/connect", headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body['error']).to eq('not_configured')
      delete "#{base}/tiktok_shop/connections/#{connection.id}", headers: admin.create_new_auth_token, as: :json
      expect(response).to have_http_status(:no_content)
    end
  end

  describe "a conversation's TikTok Shop section" do
    let(:paths) do
      lambda do |conversation|
        prefix = "#{base}/tiktok_shop/conversations/#{conversation.display_id}"
        [[:get, "#{prefix}/panel"], [:get, "#{prefix}/orders/576000000000000001"], [:get, "#{prefix}/products?query=lamp"], [:post, "#{prefix}/cards"]]
      end
    end

    it 'reaches each call for a TikTok Shop conversation, refused on an installation without the TikTok Shop app' do
      paths.call(tiktok_conversation).each do |verb, path|
        send(verb, path, headers: admin.create_new_auth_token, as: :json)
        if path.end_with?('/panel')
          expect(response.parsed_body).to include('state' => 'not_connected')
        else
          expect(response).to have_http_status(:conflict), "#{verb} #{path} answered #{response.status}"
          expect(response.parsed_body['error']).to eq('not_configured')
        end
      end
    end

    it 'refuses another conversation with 409 not_tiktok_shop' do
      paths.call(other_conversation).each do |verb, path|
        send(verb, path, headers: admin.create_new_auth_token, as: :json)
        expect(response).to have_http_status(:conflict)
        expect(response.parsed_body['error']).to eq('not_tiktok_shop')
      end
    end
  end

  describe "the AI agent's calls" do
    let!(:record) { connect_ai_agent(account, [connection.inbox, website]) }
    let(:bot_headers) { { 'api_access_token' => AgentBot.find(record.agent_bot_id).access_token.token } }
    let(:paths) do
      lambda do |conversation|
        prefix = "#{base}/ai/conversations/#{conversation.display_id}/tiktok"
        [[:get, "#{prefix}/orders"], [:get, "#{prefix}/orders/576000000000000001"], [:get, "#{prefix}/products?query=lamp"], [:post, "#{prefix}/cards"]]
      end
    end

    it 'reaches each call for a TikTok Shop conversation with the bot token, refused on an installation without the TikTok Shop app' do
      paths.call(tiktok_conversation).each do |verb, path|
        send(verb, path, headers: bot_headers, as: :json)
        expect(response).to have_http_status(:conflict), "#{verb} #{path} answered #{response.status}"
        expect(response.parsed_body).to include('error' => 'not_connected', 'message' => be_present)
      end
    end

    it 'refuses another conversation with 409 not_tiktok_shop, and a person with 401' do
      paths.call(other_conversation).each do |verb, path|
        send(verb, path, headers: bot_headers, as: :json)
        expect(response).to have_http_status(:conflict)
        expect(response.parsed_body).to include('error' => 'not_tiktok_shop', 'message' => be_present)
      end
      get "#{base}/ai/conversations/#{tiktok_conversation.display_id}/tiktok/orders", headers: admin.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unauthorized)
    end

    it "names the channel in the conversation's history" do
      get "#{base}/ai/conversations/#{tiktok_conversation.display_id}/messages", headers: bot_headers, as: :json
      expect(response.parsed_body['channel']).to eq('tiktok_shop')

      get "#{base}/ai/conversations/#{other_conversation.display_id}/messages", headers: bot_headers, as: :json
      expect(response.parsed_body).to include('channel' => nil)
    end
  end
end
