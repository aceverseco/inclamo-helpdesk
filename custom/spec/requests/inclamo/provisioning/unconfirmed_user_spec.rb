# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/entry_requests')

# The app names an email Shopify verified, and the helpdesk has a user with it
# who never confirmed it: anybody could have registered that user. What they
# left on it must open nothing of the store's account.
RSpec.describe 'App provisioning: an email registered and never confirmed', type: :request do
  include_context 'with app admin entry'

  let(:email) { 'alex@example.test' }
  let(:strangers_password) { 'Strangers1!' }

  before { GlobalConfig.clear_cache }
  after { GlobalConfig.clear_cache }

  # A registration on Chatwoot's own sign-up page, open for the call. With
  # `api_only` the installation has no pages, and the answer is a session and
  # an API key.
  def register(api_only: false)
    with_modified_env ENABLE_ACCOUNT_SIGNUP: 'true', CW_API_ONLY_SERVER: api_only.to_s do
      post '/api/v1/accounts', as: :json, params: { account_name: 'Not the store', user_full_name: 'Somebody Else', email: email,
                                                    password: strangers_password }
    end
    expect(response).to have_http_status(:ok)
    User.from_email(email).tap { |user| expect(user).not_to be_confirmed }
  end

  def sign_in_with(password)
    post '/auth/sign_in', params: { email: email, password: password }, as: :json
    response
  end

  def conversations_of(account, headers)
    get "/api/v1/accounts/#{account.id}/conversations", headers: headers
    response
  end

  def session_of(answer)
    %w[access-token token-type client expiry uid].index_with { |name| answer.headers[name] }
  end

  describe 'what the registration left' do
    it 'is a password that signs nobody in, before and after the merchant comes in from Shopify' do
      register

      provision
      expect(response).to have_http_status(:created)
      expect(sign_in_with(strangers_password)).to have_http_status(:unauthorized)

      ask_entry
      open_entry(entry_url)
      expect(dashboard_session).to be_present
      expect(sign_in_with(strangers_password)).to have_http_status(:unauthorized)
    end

    it 'is a session and an API key that read nothing of the store\'s account' do
      register(api_only: true)
      session = session_of(response)
      key = { 'api_access_token' => response.parsed_body.dig('data', 'access_token') }
      [session, key].each do |headers|
        get '/api/v1/profile', headers: headers
        expect(response).to have_http_status(:ok)
      end

      provision
      account = provisioned.account

      expect(conversations_of(account, session)).to have_http_status(:unauthorized)
      expect(conversations_of(account, key)).to have_http_status(:unauthorized)
    end
  end
end
