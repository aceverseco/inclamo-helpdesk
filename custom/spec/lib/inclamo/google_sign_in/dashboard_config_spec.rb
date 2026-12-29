# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/google_sign_in_requests')

# The login page itself needs the built interface; what it hands to the
# interface (window.globalConfig) is read here.
RSpec.describe Inclamo::GoogleSignIn::DashboardConfig do
  include_context 'with sign-in with Google'

  def global_config
    controller = DashboardController.new
    controller.send(:set_global_config)
    controller.instance_variable_get(:@global_config).to_json
  end

  it 'tells the login page that Google is offered, and nothing of the client' do
    expect(JSON.parse(global_config)).to include('INCLAMO_GOOGLE_SIGN_IN' => true)
    expect(JSON.parse(global_config)).to include('INSTALLATION_NAME', 'APP_VERSION')
    expect(global_config).not_to match(/client-id-for-specs|client-secret-for-specs/)
  end

  it 'tells it that Google is not offered while anything is missing' do
    %w[INCLAMO_APP_PROVISIONING_SECRET INCLAMO_GOOGLE_CLIENT_ID INCLAMO_GOOGLE_CLIENT_SECRET].each do |name|
      with_modified_env(name => nil) { expect(JSON.parse(global_config)['INCLAMO_GOOGLE_SIGN_IN']).to be(false) }
    end
    Rack::Attack.enabled = false
    expect(JSON.parse(global_config)['INCLAMO_GOOGLE_SIGN_IN']).to be(false)
  end
end
