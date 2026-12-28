# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/google_sign_in_requests')

# What is taken from Google and what is not: an answer made for this helpdesk,
# this attempt and this browser, used for the first time, that calls the email
# verified and names a mailbox Google runs. Anything else signs nobody in.
RSpec.describe 'Sign-in with Google: the answer', type: :request do
  include_context 'with sign-in with Google'

  let!(:account) { store_account }
  let!(:alex) { member(account, GoogleSignInRequests::EMAIL, role: :administrator) }
  let(:try_again) { 'google-failed' }

  it 'signs in the person Google names, and exchanges the code once' do
    press_button
    google = stub_google(token: identity_token)

    come_back

    expect(response).to have_http_status(:found)
    expect(response.location).to eq("/app/accounts/#{account.id}/dashboard")
    expect_not_kept_by_the_browser
    get '/api/v1/profile', headers: dashboard_session
    expect(response.parsed_body).to include('id' => alex.id, 'email' => GoogleSignInRequests::EMAIL)
    expect(google.with(body: hash_including(code: GoogleSignInRequests::CODE, client_secret: GoogleSignInRequests::CLIENT_SECRET)))
      .to have_been_requested.once
  end

  describe 'the attempt' do
    before { press_button }

    it 'is for the browser that started it' do
      google = stub_google(token: identity_token)
      reset!

      come_back

      expect_login_page(try_again)
      expect(google).not_to have_been_requested
    end

    it 'is used once' do
      google = stub_google(token: identity_token)
      come_back
      expect(dashboard_session).to be_present

      come_back

      expect_login_page(try_again)
      expect(google).to have_been_requested.once
    end

    it 'is over after 16 minutes' do
      google = stub_google(token: identity_token)

      travel_to(16.minutes.from_now) { come_back }

      expect_login_page(try_again)
      expect(google).not_to have_been_requested
    end

    it 'is not one with a state we did not make, or none' do
      google = stub_google(token: identity_token)
      [SecureRandom.urlsafe_base64(32), "#{asked['state']}x", '', nil, ['a']].each do |state|
        come_back(code: GoogleSignInRequests::CODE, state: state)
        expect_login_page(try_again)
      end
      expect(google).not_to have_been_requested

      # None of them ended the one this browser started.
      come_back
      expect(dashboard_session).to be_present
    end

    it 'is the later one of two presses in one browser, also when the earlier is answered first' do
      earlier = asked['state']
      press_button
      google = stub_google(token: identity_token)

      come_back(code: GoogleSignInRequests::CODE, state: earlier)
      expect_login_page(try_again)
      expect(google).not_to have_been_requested

      come_back
      expect(dashboard_session).to be_present
      expect(google).to have_been_requested.once
    end

    it 'is not one that was started for something else' do
      google = stub_google(token: identity_token)
      other = Inclamo::GoogleSignIn::Attempt.issue(purpose: 'something else')
      reset!
      cookies[Inclamo::GoogleSignIn::Attempt::COOKIE] = other.browser_token

      come_back(code: GoogleSignInRequests::CODE, state: other.state)

      expect_login_page(try_again)
      expect(google).not_to have_been_requested
    end
  end

  describe 'what Google sends the browser back with' do
    before { press_button }

    it 'is a refusal of the person\'s own: they are back on the login page, which says nothing' do
      google = stub_google(token: identity_token)

      come_back(error: 'access_denied')

      expect_login_page(nil)
      expect(google).not_to have_been_requested
      come_back
      expect_login_page(try_again)
    end

    it 'is another error, or no code that reads' do
      google = stub_google(token: identity_token)
      [{ error: 'server_error' }, { error: 'server_error', code: GoogleSignInRequests::CODE }, {}, { code: '' }, { code: ['a'] }].each do |params|
        press_button
        come_back(params)
        expect_login_page(try_again)
      end
      expect(google).not_to have_been_requested
    end
  end

  describe 'what Google answers our server' do
    before { press_button }

    it 'is a refusal of the code, or a redirect' do
      stub_google(status: 400, body: { error: 'invalid_grant' }.to_json)
      come_back
      expect_login_page(try_again)

      press_button
      stub_request(:post, GoogleSignInRequests::TOKEN_URL).to_return(status: 302, headers: { 'Location' => 'https://elsewhere.example.test/' })
      come_back
      expect_login_page(try_again)
    end

    it 'does not come in time, or not at all' do
      [Net::ReadTimeout, Errno::ECONNREFUSED, SocketError, OpenSSL::SSL::SSLError].each do |failure|
        press_button
        stub_request(:post, GoogleSignInRequests::TOKEN_URL).to_raise(failure)
        come_back
        expect_login_page(try_again)
      end
      press_button
      stub_request(:post, GoogleSignInRequests::TOKEN_URL).to_timeout
      come_back
      expect_login_page(try_again)
    end

    it 'does not read' do
      ['', 'not json', '[]', '{}', { id_token: nil }.to_json, { id_token: 7 }.to_json, { id_token: 'a.b.c' }.to_json, { id_token: 'abc' }.to_json,
       { id_token: signed('[]') }.to_json, { id_token: signed('not json') }.to_json].each do |body|
        press_button
        stub_google(body: body)
        come_back
        expect_login_page(try_again)
      end
    end
  end

  # Each is a good token but for one claim; the rest of the way is the same as
  # for the one that signs in above.
  describe 'a token with a claim that is wrong or missing' do
    { 'another issuer' => { iss: 'https://accounts.example.test' }, 'no issuer' => { iss: nil },
      'another client\'s token' => { aud: 'another-client.apps.googleusercontent.com' }, 'no audience' => { aud: nil },
      'several audiences' => { aud: [GoogleSignInRequests::CLIENT_ID, 'another-client'] },
      'a token that ran out' => { exp: 1.minute.ago.to_i }, 'no end' => { exp: nil }, 'an end that does not read' => { exp: 'tomorrow' },
      'another attempt\'s nonce' => { nonce: SecureRandom.urlsafe_base64(32) }, 'no nonce' => { nonce: nil },
      'an email that is not verified' => { email_verified: false }, 'an email it does not say is verified' => { email_verified: nil },
      'a verified that is only a word' => { email_verified: 'true' },
      'a Workspace email that is not verified' => { email_verified: false, hd: 'workspace.example.test' },
      'no email' => { email: nil }, 'an email that does not read' => { email: 'alex.example' } }.each do |what, claims|
      it "signs nobody in: #{what}" do
        before = stored(alex)

        sign_in_with_google(**claims)

        expect_login_page(try_again)
        expect(stored(alex)).to eq(before)
      end
    end

    it 'takes the other name Google gives itself' do
      sign_in_with_google(iss: 'accounts.google.com')

      expect(dashboard_session).to be_present
    end
  end

  describe 'the mailbox' do
    let(:use_your_password) { 'google-other-mailbox' }

    it 'is at gmail.com, in any case of its letters' do
      sign_in_with_google(email: 'Alex.Example@Gmail.com')

      expect(dashboard_session).to be_present
    end

    it 'is of the Workspace Google names' do
      sam = member(account, 'sam@workspace.example.test')

      sign_in_with_google(email: 'sam@workspace.example.test', hd: 'workspace.example.test')

      get '/api/v1/profile', headers: dashboard_session
      expect(response.parsed_body['id']).to eq(sam.id)
    end

    # Verified each time, and a user has each of them.
    ['sam@example.test', 'sam@gmail.com.example.test', 'gmail.com@example.test', 'sam@notgmail.com', 'sam@mail.gmail.com'].each do |email|
      it "is not one Google runs: #{email}" do
        sam = member(account, email)
        before = stored(sam)

        sign_in_with_google(email: email)

        expect_login_page(use_your_password)
        expect(stored(sam)).to eq(before)
      end
    end

    it 'is not one Google runs when the Workspace it names does not read' do
      member(account, 'sam@example.test')
      ['', ' ', true, ['example.test']].each do |workspace|
        sign_in_with_google(email: 'sam@example.test', hd: workspace)
        expect_login_page(use_your_password)
      end
    end

    it 'is answered in the same words whether or not a user has it' do
      expect { sign_in_with_google(email: 'nobody@example.test') }.to not_change(User, :count).and not_change(Account, :count)

      expect_login_page(use_your_password)
    end
  end
end
