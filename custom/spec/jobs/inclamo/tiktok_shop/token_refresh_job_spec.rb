# frozen_string_literal: true

require 'rails_helper'

# A connected shop's tokens (capability tiktok-shop-channel, requirement
# "Tokens are refreshed and a disconnected shop stops"): renewed before the
# access token runs out; a refused renewal or an authorization that ran out
# stops the shop. TikTok's authorization server is stubbed.
RSpec.describe Inclamo::TiktokShop::TokenRefreshJob do
  let(:tiktok_app) { { TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs', TIKTOK_SHOP_SERVICE_ID: '7000000000000000999' } }
  let(:refresh_url) { 'https://auth.tiktok-shops.com/api/v2/token/refresh' }
  let(:account) { create(:account) }
  let(:granted) do
    { access_token: 'renewed-access-token-for-specs', access_token_expire_in: 7.days.from_now.to_i,
      refresh_token: 'renewed-refresh-token-for-specs', refresh_token_expire_in: 300.days.from_now.to_i,
      seller_base_region: 'GB', user_type: 0, granted_scopes: %w[seller.authorization.info seller.customer_service] }
  end

  around { |example| with_modified_env(tiktok_app) { example.run } }

  def stub_refresh(response = { status: 200, body: { code: 0, message: 'success', request_id: 'req-for-specs', data: granted }.to_json })
    stub_request(:get, refresh_url)
      .with(query: hash_including(app_key: 'app-key-for-specs', refresh_token: 'tiktok-refresh-token-for-specs', grant_type: 'refresh_token'))
      .to_return(response)
  end

  def shop(**attributes)
    create(:inclamo_tiktok_shop_connection, :with_inbox, account: account, **attributes)
  end

  it 'renews an access token that runs out within two days, and leaves the others alone' do
    due = shop(access_token_expires_at: 1.day.from_now)
    # Another authorization: shops of one authorization share the renewal.
    fresh = shop(access_token_expires_at: 5.days.from_now, refresh_token: 'another-refresh-token-for-specs')
    stub = stub_refresh

    described_class.perform_now

    expect(stub).to have_been_requested.once
    expect(due.reload).to have_attributes(status: 'connected', access_token: 'renewed-access-token-for-specs',
                                          refresh_token: 'renewed-refresh-token-for-specs', last_error: nil)
    expect(due.access_token_expires_at).to be_within(1.minute).of(7.days.from_now)
    expect(fresh.reload.access_token).to eq('tiktok-access-token-for-specs')
  end

  it 'gives the new tokens to the other shops of the same authorization' do
    first = shop(access_token_expires_at: 1.day.from_now)
    second = shop(access_token_expires_at: 1.day.from_now)
    stub = stub_refresh

    described_class.perform_now

    expect(stub).to have_been_requested.once
    expect([first.reload.access_token, second.reload.access_token]).to all(eq('renewed-access-token-for-specs'))
  end

  it 'renews only the named shop when given one' do
    named = shop(access_token_expires_at: 1.day.from_now)
    create(:inclamo_tiktok_shop_connection, access_token_expires_at: 1.day.from_now, refresh_token: 'another-refresh-token-for-specs')
    stub = stub_refresh

    described_class.perform_now(named.id)

    expect(stub).to have_been_requested.once
    expect(named.reload.access_token).to eq('renewed-access-token-for-specs')
  end

  describe 'a renewal TikTok refuses' do
    let!(:connection) { shop(access_token_expires_at: 1.hour.from_now) }
    let!(:pending_one) do
      create(:agent_bot_inbox, inbox: connection.inbox, agent_bot: create(:agent_bot, account: account))
      create(:conversation, account: account, inbox: connection.inbox, status: :pending)
    end

    it 'stops the shop: its tokens are erased and the pending conversations go to the team' do
      stub_refresh({ status: 200, body: { code: 105_002, message: 'invalid refresh token', request_id: 'req-for-specs' }.to_json })

      described_class.perform_now

      connection.reload
      expect(connection).to have_attributes(status: 'revoked', last_error: 'refresh_refused', access_token: nil, refresh_token: nil)
      expect(Inclamo::TiktokShopConnection.active_for_shop(connection.shop_id)).to be_nil
      expect(pending_one.reload).to be_open
    end

    # The saved documentation lists no error codes of the refresh: an unknown
    # refusal may pass, and the access token still works for now.
    it 'keeps the shop on a refusal with an unknown code while its access token still works, and tries again' do
      stub_refresh({ status: 200, body: { code: 36_009_004, message: 'system busy, try later', request_id: 'req-for-specs' }.to_json })

      described_class.perform_now

      expect(connection.reload).to have_attributes(status: 'connected', last_error: 'refresh_failed', access_token: 'tiktok-access-token-for-specs',
                                                   refresh_token: 'tiktok-refresh-token-for-specs')
      expect(pending_one.reload).to be_pending
    end

    it 'stops the shop on that refusal once its access token has run out' do
      connection.update!(access_token_expires_at: 1.minute.ago)
      stub_refresh({ status: 200, body: { code: 36_009_004, message: 'system busy, try later', request_id: 'req-for-specs' }.to_json })

      described_class.perform_now

      expect(connection.reload).to have_attributes(status: 'revoked', last_error: 'refresh_refused', access_token: nil)
    end
  end

  it 'stops a shop whose authorization ran out, without asking TikTok' do
    connection = shop(access_token_expires_at: 1.hour.ago, refresh_token_expires_at: 1.minute.ago)

    described_class.perform_now

    expect(a_request(:get, refresh_url).with(query: hash_including({}))).not_to have_been_made
    expect(connection.reload).to have_attributes(status: 'expired', last_error: 'authorization_expired', access_token: nil)
  end

  it 'keeps the shop connected and tries again later when TikTok does not answer' do
    connection = shop(access_token_expires_at: 1.day.from_now)
    stub_refresh({ status: 503, body: '' })

    described_class.perform_now

    expect(connection.reload).to have_attributes(status: 'connected', last_error: 'refresh_failed', access_token: 'tiktok-access-token-for-specs')
  end

  it 'leaves a renewal already running alone' do
    connection = shop(access_token_expires_at: 1.day.from_now)
    Redis::Alfred.set(format(Inclamo::TiktokShop::TokenRenewal::LOCK_KEY, id: connection.id), 'another-run', nx: true, ex: 60)

    expect(Inclamo::TiktokShop::TokenRenewal.call(connection)).to eq(:busy)
    expect(a_request(:get, refresh_url).with(query: hash_including({}))).not_to have_been_made
  ensure
    Redis::Alfred.delete(format(Inclamo::TiktokShop::TokenRenewal::LOCK_KEY, id: connection.id)) if connection
  end

  it 'does nothing on an installation without the TikTok Shop app, nor for a stopped shop' do
    connection = shop(access_token_expires_at: 1.day.from_now)

    with_modified_env(TIKTOK_SHOP_APP_SECRET: nil) { described_class.perform_now }
    expect(connection.reload.access_token).to eq('tiktok-access-token-for-specs')

    connection.disconnect!
    described_class.perform_now
    expect(a_request(:get, refresh_url).with(query: hash_including({}))).not_to have_been_made
  end
end
