# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/google_sign_in_requests')

# Where the login page's button leads, and that nothing of it is there on an
# installation whose operator did not set it up.
RSpec.describe 'Sign-in with Google: the start, and what keeps it closed', type: :request do
  include_context 'with sign-in with Google'

  def expect_unknown_addresses
    [GoogleSignInRequests::START, "#{GoogleSignInRequests::CALLBACK}?state=#{SecureRandom.urlsafe_base64(32)}&code=a-code"].each do |address|
      get address
      expect(response).to have_http_status(:not_found)
      expect(Array(response.headers['Set-Cookie']).join).not_to include('inclamo_google')
      head address
      expect(response).to have_http_status(:not_found)
    end
    expect(attempt_keys).to be_empty
  end

  it 'goes to Google for the person\'s identity, email and name, with a state and a nonce of this attempt' do
    press_button

    expect(response).to have_http_status(:found)
    expect(response.location).to start_with('https://accounts.google.com/o/oauth2/v2/auth?')
    expect(asked).to include('client_id' => GoogleSignInRequests::CLIENT_ID, 'response_type' => 'code', 'scope' => 'openid email profile',
                             'redirect_uri' => "#{ProvisioningRequests::HELPDESK_URL}/inclamo/google/callback", 'prompt' => 'select_account')
    expect(asked.values_at('state', 'nonce')).to all(match(/\A[A-Za-z0-9_-]{43}\z/))
    expect_not_kept_by_the_browser
    first = asked
    press_button
    expect(asked.values_at('state', 'nonce') & first.values_at('state', 'nonce')).to be_empty
  end

  it 'starts nothing for a HEAD, and uses no attempt up for one' do
    head GoogleSignInRequests::START
    expect(response).to have_http_status(:no_content)
    expect(attempt_keys).to be_empty

    press_button
    head "#{GoogleSignInRequests::CALLBACK}?#{{ state: asked['state'], code: GoogleSignInRequests::CODE }.to_query}"
    expect(response).to have_http_status(:no_content)
    expect(attempt_keys.size).to eq(1)
  end

  %w[INCLAMO_APP_PROVISIONING_SECRET INCLAMO_GOOGLE_CLIENT_ID INCLAMO_GOOGLE_CLIENT_SECRET].each do |name|
    it "has no address without #{name}" do
      with_modified_env(name => nil) { expect_unknown_addresses }
    end
  end

  it 'has no address while request limits are off' do
    Rack::Attack.enabled = false

    expect_unknown_addresses
  end

  it 'asks with the client of its own, and is not opened by Chatwoot\'s, which also offers to connect a Google mailbox' do
    with_modified_env(GOOGLE_OAUTH_CLIENT_ID: 'client-id-of-chatwoot', GOOGLE_OAUTH_CLIENT_SECRET: 'client-secret-of-chatwoot') do
      with_modified_env(INCLAMO_GOOGLE_CLIENT_ID: nil, INCLAMO_GOOGLE_CLIENT_SECRET: nil) { expect_unknown_addresses }

      press_button
      expect(asked).to include('client_id' => GoogleSignInRequests::CLIENT_ID, 'scope' => 'openid email profile')
    end
  end
end
