# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::TiktokShop do
  let(:app) { { TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs', TIKTOK_SHOP_SERVICE_ID: '7000000000000000999' } }

  it 'is configured only with the key, the secret and the service id' do
    with_modified_env(app) { expect(described_class).to be_configured }
    with_modified_env(app.merge(TIKTOK_SHOP_APP_SECRET: '')) { expect(described_class).not_to be_configured }
    with_modified_env(app.merge(TIKTOK_SHOP_APP_KEY: nil)) { expect(described_class).not_to be_configured }
    with_modified_env(app.merge(TIKTOK_SHOP_SERVICE_ID: ' ')) { expect(described_class).not_to be_configured }
  end

  it "leaves the channel hidden for a region it does not know, and picks the market's authorization page" do
    with_modified_env(app.merge(TIKTOK_SHOP_AUTH_REGION: 'eu')) { expect(described_class).not_to be_configured }
    with_modified_env(app.merge(TIKTOK_SHOP_AUTH_REGION: 'US')) do
      expect(described_class.authorize_url(state: 'signed state'))
        .to eq('https://services.us.tiktokshop.com/open/authorize?service_id=7000000000000000999&state=signed+state')
    end
    with_modified_env(app.merge(TIKTOK_SHOP_AUTH_REGION: nil)) do
      expect(described_class.authorize_url(state: 's')).to start_with('https://services.tiktokshop.com/open/authorize?service_id=')
    end
  end

  it "calls TikTok's own addresses outside the end-to-end environment" do
    with_modified_env(INCLAMO_TIKTOK_SHOP_API_URL: 'http://stand-in.test', INCLAMO_E2E: nil) do
      expect(described_class.api_base_url).to eq('https://open-api.tiktokglobalshop.com')
    end
    with_modified_env(INCLAMO_TIKTOK_SHOP_API_URL: 'http://stand-in.test', INCLAMO_E2E: '1') do
      expect(described_class.api_base_url).to eq('http://stand-in.test')
    end
  end
end
