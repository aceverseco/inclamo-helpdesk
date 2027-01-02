# frozen_string_literal: true

require Rails.root.join('custom/spec/support/website_sign_up_requests')

# Plays a person who signs up by e-mail in request specs: asks for the letter on
# the sign-up page, reads it, opens its link and gives a name and a password. No
# letter leaves the process.
module SignUpByEmailRequests
  include WebsiteSignUpRequests

  ASK = '/inclamo/sign-up/email'
  CONFIRM = '/inclamo/sign-up/confirm'
  SENDER = 'hello@example.test'
  NAME = 'Alex Example'
  PASSWORD = 'OwnPassword1!'
  SETTINGS = { INCLAMO_SIGNUP_EMAIL: 'true', SMTP_ADDRESS: 'mail.example.test', MAILER_SENDER_EMAIL: "Example Helpdesk <#{SENDER}>" }.freeze
  CHECK_MAIL = 'Check your mail: we sent you a letter with a link. It works for 24 hours. No letter? Look in spam or ask again.'

  # The page's form as the browser sends it with the e-mail's button; a field
  # given as nil is left out.
  def ask_for_letter(address = email, website: 'example.com', no_website: nil, terms: '1', version: '2026-12',
                     captcha: WebsiteSignUpRequests::CAPTCHA_ANSWER, lang: 'en', headers: {})
    fields = { website: website, no_website: no_website, terms: terms, terms_version: version, email: address }.compact
    post ASK, params: { lang: lang, sign_up: fields, 'h-captcha-response' => captcha }.compact,
              headers: { 'HTTP_USER_AGENT' => EntryRequests::BROWSER }.merge(headers)
    response
  end

  # The jobs that wait at this moment; one that is to be tried again waits on.
  def send_letters
    perform_enqueued_jobs(only: Inclamo::WebsiteSignUp::LetterJob)
  end

  def letters(address = email)
    ActionMailer::Base.deliveries.select { |letter| letter.to == [address] }
  end

  # The link of the newest letter, asked for and sent.
  def link_for(address = email, **)
    ask_for_letter(address, **)
    send_letters
    link_in(letters(address).last)
  end

  def link_in(letter)
    letter.body.decoded.force_encoding('UTF-8')[%r{https://\S+}]
  end

  def secret_of(link)
    link.split('/').last
  end

  def open_link(link)
    get URI.parse(link).path, headers: { 'HTTP_USER_AGENT' => EntryRequests::BROWSER }
    response
  end

  # The letter's page as the browser of a new person sends it; a field given as
  # nil is left out.
  def choose_password(link, password = PASSWORD, name: NAME, version: '2026-12', headers: {})
    fields = { secret: secret_of(link), terms_version: version, website: 'of-the-page', email: 'of-the-page', name: name, password: password }.compact
    post CONFIRM, params: { sign_up: fields }, headers: { 'HTTP_USER_AGENT' => EntryRequests::BROWSER }.merge(headers)
    response
  end

  # The page of a user who confirmed the e-mail, which has the button alone.
  def press_the_button(link)
    choose_password(link, nil, name: nil)
  end

  def sign_up_by_email(address = email, password: PASSWORD, **)
    choose_password(link_for(address, **), password)
  end

  # On the login page, which says in the sign-up's language that their account
  # is ready, and without a session. One made for them now opens on its setup
  # once they are signed in.
  def expect_sent_to_sign_in(made: nil, locale: 'en')
    expect(response).to have_http_status(:found)
    query = { error: 'account-ready', locale: locale }
    query.update(redirect_url: 'settings/setup', sso_account_id: made.id) if made
    expect(response.location).to eq("/app/login?#{query.to_query}")
    expect(dashboard_session).to be_nil
  end

  def sign_up_keys
    keys = []
    Redis::Alfred.scan_each(match: 'INCLAMO_SIGN_UP_*') { |key| keys << key }
    keys
  end
end

# A hosted helpdesk whose operator opened both ways of website sign-up.
RSpec.shared_context 'with sign-up by e-mail' do
  include_context 'with website sign-up'
  include SignUpByEmailRequests

  around do |example|
    # Without a mail server in the environment Chatwoot hands mail to sendmail.
    mailer = Inclamo::WebsiteSignUp::Mailer
    previous = mailer.delivery_method
    mailer.delivery_method = :test
    ActionMailer::Base.deliveries.clear
    with_modified_env(SignUpByEmailRequests::SETTINGS) { example.run }
  ensure
    mailer.delivery_method = previous
  end

  after { sign_up_keys.each { |key| Redis::Alfred.delete(key) } }
end
