# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

# The account's TikTok Shop connections (capability tiktok-shop-channel,
# docs/tiktok-shop-channel.md): the list every member reads, Connect and
# Disconnect for administrators.
RSpec.describe 'TikTok Shop connections', type: :request do
  include AiServiceStubs

  let(:tiktok_app) { { TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs', TIKTOK_SHOP_SERVICE_ID: '7000000000000000999' } }
  let(:account) { create(:account) }
  let!(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:base) { "/api/v1/accounts/#{account.id}/inclamo/tiktok_shop/connections" }

  around { |example| with_modified_env(tiktok_app) { example.run } }

  describe 'the list' do
    let!(:stopped) do
      create(:inclamo_tiktok_shop_connection, :with_inbox, account: account, shop_name: 'Old Example Shop').tap { |record| record.revoke!('seller_deauthorization') }
    end
    let!(:connected) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account, shop_name: 'Example TikTok Shop') }

    before { create(:inclamo_tiktok_shop_connection, :with_inbox, shop_name: 'Shop of another account') }

    it "shows every member the account's shops, connected first, without a token" do
      get base, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body).to include('configured' => true, 'encryption_configured' => true)
      expect(body['connections'].pluck('shop_name')).to eq(['Example TikTok Shop', 'Old Example Shop'])
      expect(body['connections'].first).to include(
        'id' => connected.id, 'shop_id' => connected.shop_id, 'status' => 'connected', 'reason' => nil, 'inbox_id' => connected.inbox_id,
        'inbox_name' => connected.inbox.name, 'ai_agent' => false, 'disconnected_at' => nil, 'authorization_expires_at' => be_present
      )
      expect(body['connections'].last).to include('status' => 'revoked', 'reason' => 'seller_deauthorization', 'disconnected_at' => be_present,
                                                  'authorization_expires_at' => nil)
      expect(response.body).not_to include('tiktok-access-token-for-specs', 'tiktok-refresh-token-for-specs', 'ROW_shop-cipher-for-specs')
    end

    it "says which shop's inbox the AI agent answers" do
      connect_ai_agent(account, [connected.inbox])

      get base, headers: admin.create_new_auth_token, as: :json

      expect(response.parsed_body['connections'].map { |one| [one['shop_name'], one['ai_agent']] })
        .to eq([['Example TikTok Shop', true], ['Old Example Shop', false]])
    end

    it 'shows a shop whose inbox was deleted as disconnected' do
      connected.inbox.destroy!

      get base, headers: admin.create_new_auth_token, as: :json

      shop = response.parsed_body['connections'].find { |one| one['id'] == connected.id }
      expect(shop).to include('status' => 'disconnected', 'reason' => 'inbox_deleted', 'inbox_id' => nil, 'inbox_name' => nil)
    end

    it 'says when the installation does not offer TikTok Shop' do
      with_modified_env(TIKTOK_SHOP_APP_SECRET: nil) do
        get base, headers: admin.create_new_auth_token, as: :json
      end

      expect(response.parsed_body['configured']).to be(false)
    end
  end

  describe 'Connect' do
    it "answers TikTok's authorization address with a signed state, and gives this browser the callback's cookie" do
      post "#{base}/connect", headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      url = URI.parse(response.parsed_body['authorize_url'])
      query = Rack::Utils.parse_query(url.query)
      expect("#{url.scheme}://#{url.host}#{url.path}").to eq('https://services.tiktokshop.com/open/authorize')
      expect(query['service_id']).to eq('7000000000000000999')
      expect(query['state']).to match(/\A#{account.id}\.#{admin.id}\.[A-Za-z0-9_-]{43}\.[0-9a-f]{64}\z/)
      cookie = response.headers['Set-Cookie'].to_s
      expect(cookie).to include('inclamo_tiktok_shop_connect=', 'path=/inclamo/tiktok-shop/callback')
      expect(cookie.downcase).to include('httponly', 'samesite=lax')
    end

    it 'gives every press its own state' do
      first, second = Array.new(2) do
        post "#{base}/connect", headers: admin.create_new_auth_token, as: :json
        Rack::Utils.parse_query(URI.parse(response.parsed_body['authorize_url']).query)['state']
      end

      expect(first).not_to eq(second)
    end

    it 'is refused to a member who is not an administrator' do
      post "#{base}/connect", headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body['error']).to eq('forbidden')
    end

    it 'is refused on an installation without the TikTok Shop app or without encryption' do
      with_modified_env(TIKTOK_SHOP_SERVICE_ID: nil) do
        post "#{base}/connect", headers: admin.create_new_auth_token, as: :json
      end
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to include('error' => 'not_configured', 'message' => be_present)

      allow(Chatwoot).to receive(:encryption_configured?).and_return(false)
      post "#{base}/connect", headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body['error']).to eq('encryption_not_configured')
    end
  end

  describe 'Disconnect' do
    let!(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
    let(:record) { connect_ai_agent(account, [connection.inbox]) }
    let!(:pending_one) do
      record
      create(:conversation, account: account, inbox: connection.inbox, status: :pending)
    end

    it 'stops the shop, erases its tokens and hands the pending conversations to the team, keeping the inbox and its history' do
      delete "#{base}/#{connection.id}", headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:no_content)
      connection.reload
      expect(connection).to be_disconnected
      expect([connection.access_token, connection.refresh_token]).to all(be_nil)
      expect(Inclamo::TiktokShopConnection.active_for_shop(connection.shop_id)).to be_nil
      expect(pending_one.reload).to be_open
      expect(Inbox.exists?(connection.inbox_id)).to be(true)
      expect(Conversation.exists?(pending_one.id)).to be(true)

      get base, headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body['connections'].first).to include('status' => 'disconnected')
    end

    it 'is refused to a member who is not an administrator, and finds no shop of another account' do
      delete "#{base}/#{connection.id}", headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:forbidden)
      expect(connection.reload).to be_connected

      elsewhere = create(:inclamo_tiktok_shop_connection)
      delete "#{base}/#{elsewhere.id}", headers: admin.create_new_auth_token, as: :json
      expect(response).to have_http_status(:not_found)
      expect(elsewhere.reload).to be_connected
    end
  end

  describe 'the seller revokes the app' do
    let!(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }

    it 'shows the shop as disconnected by TikTok, with its tokens erased' do
      connection.revoke!('seller_deauthorization')

      get base, headers: admin.create_new_auth_token, as: :json

      expect(response.parsed_body['connections'].first).to include('status' => 'revoked', 'reason' => 'seller_deauthorization')
      expect(connection.reload.access_token).to be_nil
    end
  end
end
