# frozen_string_literal: true

require Rails.root.join('custom/spec/support/entry_requests')

# Plays a person who signs in with Google in request specs: presses the login
# page's button and comes back with what Google sends. Nothing here reaches
# Google: its token address is stubbed, and the identity token is made here.
module GoogleSignInRequests
  include EntryRequests

  START = '/inclamo/sign-in/google'
  CALLBACK = '/inclamo/google/callback'
  TOKEN_URL = 'https://oauth2.googleapis.com/token'
  CLIENT_ID = 'client-id-for-specs.apps.googleusercontent.com'
  CLIENT_SECRET = 'client-secret-for-specs'
  CODE = 'code-for-specs'
  EMAIL = 'alex.example@gmail.com'

  # Presses the button. What Google's page is asked for, as its address says it.
  def press_button(headers: {})
    get START, headers: { 'HTTP_USER_AGENT' => EntryRequests::BROWSER }.merge(headers)
    @asked = Rack::Utils.parse_query(URI.parse(response.location).query)
  end

  attr_reader :asked

  # What Google's identity token says; `claims` are laid over a good one, and
  # a claim given as nil is left out.
  def identity(**claims)
    { iss: 'https://accounts.google.com', aud: CLIENT_ID, azp: CLIENT_ID, sub: '110000000000000000001', iat: Time.now.to_i, exp: 1.hour.from_now.to_i,
      nonce: asked&.fetch('nonce'), email: EMAIL, email_verified: true, name: 'Alex Example' }.merge(claims).compact
  end

  def identity_token(**claims)
    signed(identity(**claims).to_json)
  end

  # As a token is written; its signature is nobody's.
  def signed(payload)
    header = { alg: 'RS256', kid: 'a-key-of-google', typ: 'JWT' }.to_json
    [header, payload, 'signature'].map { |part| Base64.urlsafe_encode64(part, padding: false) }.join('.')
  end

  def stub_google(status: 200, body: nil, token: nil)
    body ||= { access_token: 'access-token-for-specs', expires_in: 3599, scope: 'openid', token_type: 'Bearer', id_token: token }.to_json
    stub_request(:post, TOKEN_URL).to_return(status: status, body: body, headers: { 'Content-Type' => 'application/json' })
  end

  # Google sends the browser back with a code, or with `params`.
  def come_back(params = { code: CODE })
    get CALLBACK, params: { state: asked['state'] }.merge(params), headers: { 'HTTP_USER_AGENT' => EntryRequests::BROWSER }
    response
  end

  # The whole way for the person Google describes.
  def sign_in_with_google(**claims)
    press_button
    stub_google(token: identity_token(**claims))
    come_back
  end

  # `locale` is the language of the sign-up page an attempt came from.
  def expect_login_page(error, locale: nil)
    expect(response).to have_http_status(:found)
    query = { error: error, locale: locale }.compact
    expect(response.location).to eq(query.empty? ? '/app/login' : "/app/login?#{query.to_query}")
    expect(dashboard_session).to be_nil
  end

  def expect_not_kept_by_the_browser
    expect(response.headers['Cache-Control']).to eq('no-store')
    expect(response.headers['Referrer-Policy']).to eq('no-referrer')
  end

  # Every column of a record as the database has it.
  def stored(record)
    record.class.connection.select_one("SELECT * FROM #{record.class.table_name} WHERE id = #{Integer(record.id)}")
  end

  def attempt_keys
    keys = []
    Redis::Alfred.scan_each(match: 'INCLAMO_GOOGLE_ATTEMPT::*') { |key| keys << key }
    keys
  end
end

# A hosted helpdesk whose operator set the Google client, with its request
# limits on. The specs' own requests come from 127.0.0.1, which no limit
# counts.
RSpec.shared_context 'with sign-in with Google' do
  include_context 'with app admin entry'
  include GoogleSignInRequests

  around do |example|
    enabled = Rack::Attack.enabled
    store = Rack::Attack.cache.store
    Rack::Attack.enabled = true
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
    with_modified_env(INCLAMO_GOOGLE_CLIENT_ID: GoogleSignInRequests::CLIENT_ID,
                      INCLAMO_GOOGLE_CLIENT_SECRET: GoogleSignInRequests::CLIENT_SECRET) { example.run }
  ensure
    Rack::Attack.cache.store = store
    Rack::Attack.enabled = enabled
  end

  after do
    attempt_keys.each { |key| Redis::Alfred.delete(key) }
  end
end
