# frozen_string_literal: true

require 'rails_helper'

# As Inclamo::TiktokShop::DashboardConfig: what the page hands to the interface.
RSpec.describe Inclamo::Meta::DashboardConfig do
  def global_config(accounts)
    with_modified_env(INCLAMO_META_COMMENT_ACCOUNTS: accounts) do
      controller = DashboardController.new
      controller.send(:set_global_config)
      controller.instance_variable_get(:@global_config)
    end
  end

  it 'says whether the installation offers comments to anyone, not to whom' do
    expect(global_config(nil)['INCLAMO_META_COMMENTS']).to be(false)
    expect(global_config('4711')['INCLAMO_META_COMMENTS']).to be(true)
    expect(global_config('4711').to_json).not_to include('4711')
  end

  it "keeps the rest of the installation's settings" do
    expect(global_config('*')).to include('INSTALLATION_NAME', 'INCLAMO_TIKTOK_SHOP', 'FB_APP_ID')
  end
end
