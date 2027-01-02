# frozen_string_literal: true

require Rails.root.join('custom/spec/support/google_sign_in_requests')

# Plays a person who makes an account on the sign-up page in request specs:
# fills the page in and comes back from Google. Nothing here reaches hCaptcha,
# Google or a name server.
module WebsiteSignUpRequests
  include GoogleSignInRequests

  PAGE = '/inclamo/sign-up'
  CONTINUE = '/inclamo/sign-up/google'
  CAPTCHA_URL = 'https://api.hcaptcha.com/siteverify'
  CAPTCHA_ANSWER = 'captcha-answer-for-specs'
  SETTINGS = {
    INCLAMO_SIGNUP_GOOGLE: 'true',
    INCLAMO_SIGNUP_CAPTCHA_SITE_KEY: 'captcha-site-key-for-specs',
    INCLAMO_SIGNUP_CAPTCHA_SECRET: 'captcha-secret-for-specs',
    INCLAMO_SIGNUP_TERMS_URL: 'https://terms.example.test/website',
    INCLAMO_SIGNUP_TERMS_VERSION: '2026-12',
    INCLAMO_SIGNUP_PRIVACY_URL: 'https://terms.example.test/privacy'
  }.freeze

  def open_page(browser: nil, **query)
    get PAGE, params: query, headers: { 'Accept-Language' => browser }.compact
    response
  end

  # The page's form as the browser sends it; a field given as nil is left out.
  def continue_with_google(website: 'example.com', no_website: nil, terms: '1', version: '2026-12', captcha: CAPTCHA_ANSWER, lang: 'en', headers: {})
    fields = { website: website, no_website: no_website, terms: terms, terms_version: version }.compact
    post CONTINUE, params: { lang: lang, sign_up: fields, 'h-captcha-response' => captcha }.compact,
                   headers: { 'HTTP_USER_AGENT' => EntryRequests::BROWSER }.merge(headers)
    @asked = Rack::Utils.parse_query(URI.parse(response.location).query) if response.location
    response
  end

  # The whole way for the person Google describes; `page` is what they fill in.
  def sign_up_with_google(page: {}, **claims)
    continue_with_google(**page)
    stub_google(token: identity_token(**claims))
    come_back
  end

  def stub_captcha(body = { success: true }, status: 200)
    stub_request(:post, CAPTCHA_URL).to_return(status: status, body: body.is_a?(String) ? body : body.to_json)
  end

  def document
    Nokogiri::HTML(response.body)
  end

  # The line the page has for the person, if any.
  def said
    document.at_css('#sign-up-notice')&.text&.squish
  end

  # Back on the page from Google, with a line and without a session.
  def expect_sign_up_page(notice, lang: 'en')
    expect(response).to have_http_status(:found)
    expect(response.location).to eq("#{PAGE}?#{{ lang: lang, notice: notice }.compact.to_query}")
    expect(dashboard_session).to be_nil
  end

  # What an account consists of: none of it is there after a refusal.
  def made
    [User, Account, AccountUser, Inbox, Inclamo::WebsiteAccount].map(&:count)
  end
end

# A hosted helpdesk whose operator opened website sign-up. The page is drawn
# from built assets, which a test environment does not have, so their addresses
# are made up.
RSpec.shared_context 'with website sign-up' do
  include_context 'with sign-in with Google'
  include WebsiteSignUpRequests

  around do |example|
    with_modified_env(WebsiteSignUpRequests::SETTINGS) { example.run }
  end

  before do
    allow(ViteRuby.instance.manifest).to receive(:path_for) { |name, **| "/vite-test/#{name}" }
    # Whose mail service an address is on is looked up (ValidEmail2).
    allow(Resolv::DNS).to receive(:open).and_return([])
    stub_captcha
  end
end
