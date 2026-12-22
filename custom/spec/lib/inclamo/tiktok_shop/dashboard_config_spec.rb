# frozen_string_literal: true

require 'rails_helper'

# The page itself needs the built interface; what it hands to the interface
# (window.globalConfig) is read here.
RSpec.describe Inclamo::TiktokShop::DashboardConfig do
  let(:app) do
    { TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs',
      TIKTOK_SHOP_SERVICE_ID: '7000000000000000999' }
  end

  def global_config_with(**env)
    with_modified_env(TIKTOK_SHOP_AUTH_REGION: nil, **env) do
      controller = DashboardController.new
      controller.send(:set_global_config)
      controller.instance_variable_get(:@global_config).to_json
    end
  end

  it 'tells the dashboard that the installation has a TikTok Shop app, and nothing of the app' do
    config = global_config_with(**app)

    expect(JSON.parse(config)['INCLAMO_TIKTOK_SHOP']).to be(true)
    expect(config).not_to match(/app-key-for-specs|app-secret-for-specs|7000000000000000999/)
  end

  it 'tells it that the installation has none without the key, the secret or the service id, or with an unknown region' do
    app.each_key { |name| expect(JSON.parse(global_config_with(**app, name => nil))['INCLAMO_TIKTOK_SHOP']).to be(false) }
    expect(JSON.parse(global_config_with(**app, TIKTOK_SHOP_AUTH_REGION: 'mars'))['INCLAMO_TIKTOK_SHOP']).to be(false)
  end

  it "keeps the rest of the installation's settings" do
    expect(JSON.parse(global_config_with(**app))).to include('INSTALLATION_NAME', 'APP_VERSION', 'FB_APP_ID')
  end
end
