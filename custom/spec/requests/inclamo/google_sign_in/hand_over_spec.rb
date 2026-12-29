# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/google_sign_in_requests')

# The two people who are not signed in yet when they come back from Google: a
# user with a second factor is asked for the code on the login page, and one
# who still has to set a second factor up is given the page to set a password.
# Neither has a session before.
RSpec.describe 'Sign-in with Google: before there is a session', type: :request do
  include_context 'with sign-in with Google'

  let(:email) { GoogleSignInRequests::EMAIL }
  let(:account) { store_account }

  def expect_no_session(user)
    expect(dashboard_session).to be_nil
    expect(user.reload.tokens).to be_blank
    expect(user.user_sessions).to be_empty
    expect(user.sign_in_count).to eq(0)
  end

  def session_headers
    response.headers.slice('access-token', 'client', 'uid', 'expiry', 'token-type')
  end

  def log_of_the_whole_way
    logged { sign_in_with_google }
  end

  # Another user's session, kept by this browser from before.
  def expect_the_earlier_session_gone
    cookies['cw_d_session_info'] = 'of-somebody-else'
    yield
    line = Array(response.headers['Set-Cookie']).join("\n").split("\n").find { |cookie| cookie.start_with?('cw_d_session_info=') }
    expect(line).to match(%r{\Acw_d_session_info=;.*path=/.*(?:max-age=0|1970)}i)
  end

  describe 'a user with a second factor' do
    let!(:user) do
      member(account, email).tap do |one|
        one.enable_two_factor!
        one.update!(otp_required_for_login: true)
      end
    end

    def token_from_address
      expect(response).to have_http_status(:found)
      page, fragment = response.location.split('#')
      expect(page).to eq('/app/login')
      Rack::Utils.parse_query(fragment).fetch('mfa_token')
    end

    def answer_with(token, code)
      post '/auth/sign_in', params: { mfa_token: token, otp_code: code }, as: :json
      response
    end

    it 'is asked for the code on the login page, and has a session only with it' do
      sign_in_with_google
      token = token_from_address
      expect_no_session(user)

      expect(answer_with(token, '000000')).to have_http_status(:bad_request)
      expect_no_session(user)
      get '/api/v1/profile', headers: { 'access-token' => token, 'uid' => email }
      expect(response).to have_http_status(:unauthorized)

      expect(answer_with(token, user.current_otp)).to have_http_status(:ok)
      get '/api/v1/profile', headers: session_headers
      expect(response.parsed_body).to include('email' => email)
    end

    it 'keeps their password and their second factor' do
      before = stored(user).slice('encrypted_password', 'otp_secret', 'otp_required_for_login', 'reset_password_token')

      sign_in_with_google

      expect(stored(user).slice(*before.keys)).to eq(before)
    end

    it 'leaves the token out of every log, and behind the sign no server is sent' do
      log = log_of_the_whole_way
      token = token_from_address

      expect(log).to include('/inclamo/google/callback')
      expect(log).not_to include(token)
      expect(log).not_to include('mfa_token')
      expect(URI.parse(response.location).query).to be_nil
    end

    it 'is not taken for the user whose session the browser still has' do
      expect_the_earlier_session_gone { sign_in_with_google }
    end
  end

  describe 'a user an account of theirs requires a second factor of' do
    let!(:user) { member(account, email) }
    let(:own_password) { 'OwnPassword1!' }

    before { account.update!(enforce_mfa: true) }

    def reset_token
      expect(response).to have_http_status(:found)
      expect(response.location).to start_with("#{ProvisioningRequests::HELPDESK_URL}/app/auth/password/edit?reset_password_token=")
      Rack::Utils.parse_query(URI.parse(response.location).query).fetch('reset_password_token')
    end

    def set_password(token, password)
      put '/auth/password', params: { reset_password_token: token, password: password, password_confirmation: password }, as: :json
      response
    end

    def sign_in_with(password)
      post '/auth/sign_in', params: { email: email, password: password }, as: :json
      response
    end

    it 'sets a password, then the second factor, and only then has a session' do
      sign_in_with_google
      token = reset_token
      expect_no_session(user)

      expect(set_password(token, own_password)).to have_http_status(:ok)
      expect(response.headers['access-token']).to be_nil
      expect_no_session(user)

      expect(sign_in_with(own_password)).to have_http_status(:partial_content)
      setup = response.parsed_body
      expect(setup['mfa_setup_required']).to be(true)
      expect_no_session(user)

      post '/auth/sign_in', params: { mfa_setup_token: setup.fetch('mfa_setup_token'), otp_code: user.reload.current_otp }, as: :json
      expect(response).to have_http_status(:ok)
      expect(user.reload).to be_mfa_enabled
      get '/api/v1/profile', headers: session_headers
      expect(response.parsed_body['accounts']).to contain_exactly(include('id' => account.id))
    end

    it 'keeps the password they had until they set another, by a link that works once' do
      sign_in_with_google
      token = reset_token
      expect(user.reload.valid_password?('Password1!')).to be(true)

      expect(set_password(token, own_password)).to have_http_status(:ok)
      expect(user.reload.valid_password?('Password1!')).to be(false)
      expect(set_password(token, 'AnotherPassword1!')).to have_http_status(:unprocessable_entity)
      expect(user.reload.valid_password?(own_password)).to be(true)
    end

    it 'is one who never confirmed the email too: made safe, then given the page' do
      user.update_columns(confirmed_at: nil)
      AccountUser.find_by(user: user, account: account).update!(inviter: account.administrators.first)

      sign_in_with_google

      reset_token
      expect_no_session(user)
      expect(user).to be_confirmed
      expect(user.valid_password?('Password1!')).to be(false)
    end

    it 'leaves the link out of every log' do
      log = log_of_the_whole_way
      token = reset_token
      next_request = ActionDispatch::TestRequest.create(Rack::MockRequest.env_for(response.location))

      expect(log).to include('/inclamo/google/callback')
      expect(log).not_to include(token)
      expect(log).not_to include('/app/auth/password/edit')
      expect(next_request.filtered_path).to start_with('/app/auth/password/edit?')
      expect(next_request.filtered_path).not_to include(token)
    end

    it 'is not taken for the user whose session the browser still has' do
      expect_the_earlier_session_gone { sign_in_with_google }
    end
  end
end
