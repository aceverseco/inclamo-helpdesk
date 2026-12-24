# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::TiktokShop::Token do
  let(:auth) { 'https://auth.tiktok-shops.com' }
  let(:now) { Time.zone.parse('2026-12-21 10:00:00 UTC') }
  let(:options) { { app_key: 'app-key-for-specs', app_secret: 'app-secret-for-specs', base_url: auth, now: now } }
  let(:granted) do
    { access_token: 'new-access-token-for-specs', access_token_expire_in: now.to_i + 604_800,
      refresh_token: 'new-refresh-token-for-specs', refresh_token_expire_in: now.to_i + 5_184_000,
      open_id: 'open-id-for-specs', seller_name: 'Example TikTok Shop', seller_base_region: 'GB', user_type: 0,
      granted_scopes: %w[seller.authorization.info seller.customer_service] }
  end

  def answer(data)
    { status: 200, body: { code: 0, message: 'success', request_id: 'req-3', data: data }.to_json, headers: { 'Content-Type' => 'application/json' } }
  end

  it "exchanges the authorization code once, with TikTok's grant type" do
    stub = stub_request(:get, "#{auth}/api/v2/token/get")
           .with(query: { app_key: 'app-key-for-specs', app_secret: 'app-secret-for-specs', auth_code: 'code-for-specs', grant_type: 'authorized_code' })
           .to_return(answer(granted))

    grant = described_class.exchange('code-for-specs', **options)

    expect(stub).to have_been_requested.once
    expect(grant.access_token).to eq('new-access-token-for-specs')
    expect(grant.access_token_expires_at).to eq(now + 7.days)
    expect(grant.refresh_token_expires_at).to eq(now + 60.days)
    expect(grant.granted_scopes).to eq(%w[seller.authorization.info seller.customer_service])
    expect(grant).to be_seller
    expect(grant.inspect).not_to include('new-access-token-for-specs')
  end

  it 'refreshes with the refresh token, and reads a count of seconds as such' do
    stub_request(:get, "#{auth}/api/v2/token/refresh")
      .with(query: hash_including(refresh_token: 'old-refresh-token-for-specs', grant_type: 'refresh_token'))
      .to_return(answer(granted.merge(access_token_expire_in: 3600)))

    grant = described_class.refresh('old-refresh-token-for-specs', **options)

    expect(grant.access_token_expires_at).to eq(now + 1.hour)
  end

  it 'refuses an answer without tokens, and a refusal is an error with its code' do
    stub_request(:get, "#{auth}/api/v2/token/get").with(query: hash_including({})).to_return(
      answer({}),
      { status: 200, body: { code: 36_004_004, message: 'invalid auth code', request_id: 'req-4' }.to_json }
    )

    expect { described_class.exchange('code-for-specs', **options) }.to raise_error(Inclamo::TiktokShop::Error::InvalidResponse)
    expect { described_class.exchange('code-for-specs', **options) }.to raise_error(Inclamo::TiktokShop::Error::Refused) { |error|
      expect(error.code).to eq(36_004_004)
      expect(error.message).not_to include('app-secret-for-specs')
    }
  end
end
