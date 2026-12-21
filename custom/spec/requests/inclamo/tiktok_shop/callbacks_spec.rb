# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

# Connecting a TikTok Shop (capability tiktok-shop-channel, requirement "A
# shop is connected through TikTok Shop's authorization, never by a copied
# code"): an administrator presses Connect, the seller authorizes the app on
# TikTok's page, and TikTok sends the browser back to the callback with the
# code and the state. Nothing here reaches TikTok: its authorization server
# and open API are stubbed.
RSpec.describe 'TikTok Shop authorization callback', type: :request do
  include AiServiceStubs

  let(:tiktok_app) { { TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs', TIKTOK_SHOP_SERVICE_ID: '7000000000000000999' } }
  let(:auth) { 'https://auth.tiktok-shops.com' }
  let(:api) { 'https://open-api.tiktokglobalshop.com' }
  let(:account) { create(:account) }
  let!(:admin) { create(:user, account: account, role: :administrator) }
  let(:shop) { { id: '7495000000000000101', name: 'Example TikTok Shop', region: 'GB', seller_type: 'LOCAL', cipher: 'ROW_cipher-for-specs-101', code: 'GBEXAMPLE01' } }
  let(:granted) do
    { access_token: 'new-access-token-for-specs', access_token_expire_in: 7.days.from_now.to_i,
      refresh_token: 'new-refresh-token-for-specs', refresh_token_expire_in: 365.days.from_now.to_i,
      open_id: 'open-id-for-specs', seller_name: 'Example Seller', seller_base_region: 'GB', user_type: 0,
      granted_scopes: %w[seller.authorization.info seller.customer_service seller.order.info] }
  end
  let(:settings) { "/app/accounts/#{account.id}/settings/tiktok-shop" }
  let(:told) { [] }

  around { |example| with_modified_env(tiktok_app) { example.run } }

  def answer(data, code: 0)
    { status: 200, body: { code: code, message: code.zero? ? 'success' : 'refused', request_id: 'req-for-specs', data: data }.to_json,
      headers: { 'Content-Type' => 'application/json' } }
  end

  def stub_token(response = answer(granted))
    stub_request(:get, "#{auth}/api/v2/token/get")
      .with(query: hash_including(app_key: 'app-key-for-specs', auth_code: 'code-for-specs', grant_type: 'authorized_code'))
      .to_return(response)
  end

  def stub_shops(shops)
    stub_request(:get, "#{api}/authorization/202309/shops")
      .with(query: hash_including(app_key: 'app-key-for-specs'), headers: { 'x-tts-access-token' => 'new-access-token-for-specs' })
      .to_return(answer({ shops: shops }))
  end

  # The administrator presses Connect in this browser: the state of the
  # authorization address, the cookie kept by the session.
  def press_connect(user = admin)
    post "/api/v1/accounts/#{account.id}/inclamo/tiktok_shop/connections/connect", headers: user.create_new_auth_token, as: :json
    Rack::Utils.parse_query(URI.parse(response.parsed_body['authorize_url']).query)['state']
  end

  def come_back(params)
    get '/inclamo/tiktok-shop/callback', params: params
  end

  def result
    location = URI.parse(response.location)
    [location.path, Rack::Utils.parse_query(location.query)]
  end

  describe 'a seller connects a shop' do
    let(:website) { create(:channel_widget, account: account).inbox }
    let!(:record) { connect_ai_agent(account, [website]) }

    before { resolve_ai_service_publicly }

    it 'exchanges the code once, makes the inbox of the shop and gives it to the AI agent' do
      token = stub_token
      shops = stub_shops([shop])
      stub_ai_inbox_change(told: told)

      come_back(code: 'code-for-specs', state: press_connect)

      expect(response).to have_http_status(:found)
      expect(result).to eq([settings, { 'result' => 'connected', 'connected' => '1' }])
      expect(token).to have_been_requested.once
      expect(shops).to have_been_requested.once

      connection = Inclamo::TiktokShopConnection.find_by!(account_id: account.id, shop_id: shop[:id])
      expect(connection).to have_attributes(status: 'connected', shop_cipher: shop[:cipher], shop_name: 'Example TikTok Shop', shop_region: 'GB',
                                            seller_base_region: 'GB', access_token: 'new-access-token-for-specs',
                                            refresh_token: 'new-refresh-token-for-specs', last_error: nil)
      expect(connection.granted_scopes).to include('seller.customer_service')
      expect(connection.access_token_expires_at).to be_within(1.minute).of(7.days.from_now)
      expect(Inclamo::TiktokShop::CatalogSyncJob).to have_been_enqueued.with(connection.id)

      inbox = connection.inbox
      expect(inbox).to have_attributes(name: 'TikTok Shop · Example TikTok Shop', channel_type: 'Channel::Api')
      expect(Inclamo::TiktokShop::Mapping.tiktok_inbox?(inbox)).to be(true)
      expect(inbox.members).to include(admin)
      expect(told).to eq([[website.id, inbox.id]])
      expect(record.reload.answering_inbox_ids).to eq([website.id, inbox.id])
      expect(create(:conversation, account: account, inbox: inbox.reload)).to have_attributes(status: 'pending', assignee_agent_bot_id: record.agent_bot_id)

      get "/api/v1/accounts/#{account.id}/inclamo/tiktok_shop/connections", headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body['connections']).to contain_exactly(include('shop_name' => 'Example TikTok Shop', 'status' => 'connected', 'ai_agent' => true))
    end

    it 'uses the state once: the same address again exchanges nothing' do
      token = stub_token
      stub_shops([shop])
      stub_ai_inbox_change(told: told)
      state = press_connect

      come_back(code: 'code-for-specs', state: state)
      come_back(code: 'code-for-specs', state: state)

      expect(result).to eq([settings, { 'result' => 'expired' }])
      expect(token).to have_been_requested.once
      expect(Inclamo::TiktokShopConnection.where(account_id: account.id).count).to eq(1)
    end

    it 'leaves the inbox to the team, and the page says so, when the AI service does not take it' do
      stub_token
      stub_shops([shop])
      stub_ai_inbox_change(status: 503, told: told)

      come_back(code: 'code-for-specs', state: press_connect)

      expect(result).to eq([settings, { 'result' => 'connected', 'connected' => '1' }])
      inbox = Inclamo::TiktokShopConnection.find_by!(account_id: account.id).inbox
      expect(AgentBotInbox.where(inbox_id: inbox.id)).to be_empty
      expect(create(:conversation, account: account, inbox: inbox.reload).status).to eq('open')

      get "/api/v1/accounts/#{account.id}/inclamo/tiktok_shop/connections", headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body['connections'].first).to include('status' => 'connected', 'ai_agent' => false)
    end
  end

  it 'leaves the inbox to the team when the account has no AI agent' do
    stub_token
    stub_shops([shop])

    come_back(code: 'code-for-specs', state: press_connect)

    expect(result).to eq([settings, { 'result' => 'connected', 'connected' => '1' }])
    inbox = Inclamo::TiktokShopConnection.find_by!(account_id: account.id).inbox
    expect(AgentBotInbox.where(inbox_id: inbox.id)).to be_empty
  end

  it 'makes one inbox per authorized shop' do
    stub_token
    stub_shops([shop, shop.merge(id: '7495000000000000102', name: 'Second Example Shop', cipher: 'ROW_cipher-for-specs-102')])

    come_back(code: 'code-for-specs', state: press_connect)

    expect(result).to eq([settings, { 'result' => 'connected', 'connected' => '2' }])
    names = Inclamo::TiktokShopConnection.where(account_id: account.id).map { |one| one.inbox.name }
    expect(names).to contain_exactly('TikTok Shop · Example TikTok Shop', 'TikTok Shop · Second Example Shop')
  end

  describe 'the same shop from a second account' do
    let!(:elsewhere) { create(:inclamo_tiktok_shop_connection, :with_inbox, shop_id: shop[:id]) }

    it 'makes no inbox, and the page says the shop is connected elsewhere' do
      stub_token
      stub_shops([shop])

      expect { come_back(code: 'code-for-specs', state: press_connect) }.not_to change(Inbox, :count)

      expect(result).to eq([settings, { 'result' => 'connected_elsewhere', 'elsewhere' => '1' }])
      expect(Inclamo::TiktokShopConnection.where(account_id: account.id)).to be_empty
      expect(elsewhere.reload).to be_connected
      expect(elsewhere.access_token).to eq('tiktok-access-token-for-specs')
    end

    it 'connects the other shops of the same authorization' do
      stub_token
      stub_shops([shop, shop.merge(id: '7495000000000000102', name: 'Second Example Shop', cipher: 'ROW_cipher-for-specs-102')])

      come_back(code: 'code-for-specs', state: press_connect)

      expect(result).to eq([settings, { 'result' => 'connected', 'connected' => '1', 'elsewhere' => '1' }])
      expect(Inclamo::TiktokShopConnection.where(account_id: account.id).pluck(:shop_id)).to eq(['7495000000000000102'])
    end
  end

  it 'brings a shop this account disconnected back to its row and its inbox' do
    earlier = create(:inclamo_tiktok_shop_connection, :with_inbox, account: account, shop_id: shop[:id]).tap(&:disconnect!)
    stub_token
    stub_shops([shop])

    expect { come_back(code: 'code-for-specs', state: press_connect) }.not_to change(Inbox, :count)

    expect(earlier.reload).to have_attributes(status: 'connected', access_token: 'new-access-token-for-specs', disconnected_at: nil, last_error: nil)
    expect(Inclamo::TiktokShopConnection.where(account_id: account.id).count).to eq(1)
  end

  describe 'what is refused before the code is exchanged' do
    let!(:token) { stub_token }

    after { expect(token).not_to have_been_requested }

    it 'a state the helpdesk did not make, or none' do
      state = press_connect
      come_back(code: 'code-for-specs', state: state.sub(/\.[0-9a-f]{64}\z/, ".#{'0' * 64}"))
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to include('did not start from the helpdesk')

      come_back(code: 'code-for-specs')
      expect(response).to have_http_status(:bad_request)
    end

    it 'a state changed to name another account' do
      other = create(:account)
      state = press_connect
      come_back(code: 'code-for-specs', state: state.sub(/\A\d+\./, "#{other.id}."))

      expect(response).to have_http_status(:bad_request)
    end

    it 'a state brought back by another browser' do
      state = press_connect
      reset!

      come_back(code: 'code-for-specs', state: state)

      expect(result).to eq([settings, { 'result' => 'expired' }])
    end

    it 'a seller who declined' do
      come_back(code: 'null', error: 'auth_denied', state: press_connect)

      expect(result).to eq([settings, { 'result' => 'denied' }])
    end

    it 'an administrator who is no longer one' do
      state = press_connect
      AccountUser.find_by(account_id: account.id, user_id: admin.id).update!(role: :agent)

      come_back(code: 'code-for-specs', state: state)

      expect(result).to eq([settings, { 'result' => 'forbidden' }])
    end

    it 'an installation without the TikTok Shop app' do
      state = press_connect
      with_modified_env(TIKTOK_SHOP_APP_KEY: nil) { come_back(code: 'code-for-specs', state: state) }

      expect(response).to have_http_status(:not_found)
    end

    it 'a HEAD, which uses nothing up' do
      head '/inclamo/tiktok-shop/callback', params: { code: 'code-for-specs', state: press_connect }

      expect(response).to have_http_status(:no_content)
    end
  end

  describe "what TikTok's answers lead to" do
    it 'a refused code' do
      stub_token(answer({}, code: 36_004_004))

      come_back(code: 'code-for-specs', state: press_connect)

      expect(result).to eq([settings, { 'result' => 'authorization_failed' }])
      expect(Inclamo::TiktokShopConnection.count).to eq(0)
    end

    it 'TikTok not answering' do
      stub_token
      stub_request(:get, "#{api}/authorization/202309/shops").with(query: hash_including({})).to_return(status: 502, body: '')

      come_back(code: 'code-for-specs', state: press_connect)

      expect(result).to eq([settings, { 'result' => 'tiktok_unavailable' }])
      expect(Inclamo::TiktokShopConnection.count).to eq(0)
    end

    it 'an authorization by someone who is not a seller, and one without shops' do
      stub_token(answer(granted.merge(user_type: 1)))
      come_back(code: 'code-for-specs', state: press_connect)
      expect(result).to eq([settings, { 'result' => 'not_seller' }])

      stub_token
      stub_shops([{ id: 'not an id', cipher: 'x' }, { id: '7495000000000000103', cipher: '' }])
      come_back(code: 'code-for-specs', state: press_connect)
      expect(result).to eq([settings, { 'result' => 'no_shops' }])
      expect(Inclamo::TiktokShopConnection.count).to eq(0)
    end
  end
end
