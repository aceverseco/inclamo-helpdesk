# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/website_sign_up_requests')

# The operator finds what became of an attempt to sign up in the web process's
# log: one line for each that the page refused or that came back from Google,
# with the outcome and the numbers of the user and the account, and nothing
# personal or secret in any line of the log.
RSpec.describe 'Website sign-up: the log', type: :request do
  include_context 'with website sign-up'

  let(:prefix) { '[inclamo sign-up] ' }
  let(:email) { GoogleSignInRequests::EMAIL }
  let(:person) { User.from_email(email) }

  # What must be in no line, whatever the outcome: gathered as the attempts go.
  let(:secrets) do
    [email, Digest::MD5.hexdigest(email), 'alex.example', 'Alex Example', 'the-shop-of-alex.example', GoogleSignInRequests::CODE,
     GoogleSignInRequests::CLIENT_SECRET, WebsiteSignUpRequests::CAPTCHA_ANSWER, WebsiteSignUpRequests::SETTINGS[:INCLAMO_SIGNUP_CAPTCHA_SECRET]]
  end

  # What an address may say openly: why, in which language, and which page of
  # which account opens after the sign-in.
  let(:open_words) { %w[error notice lang locale redirect_url sso_account_id] }

  # One attempt in a new browser; the one line it left.
  def line_of
    reset!
    @asked = nil
    log = logged { yield }
    secrets.push(*asked.values_at('state', 'nonce')) if asked
    page, fragment = response.location.to_s.split('#')
    secrets.push(fragment, *Rack::Utils.parse_query(page.to_s.split('?')[1]).except(*open_words).values)
    secrets.concat(dashboard_session.values_at('access-token', 'client')) if dashboard_session
    secrets.compact.each { |secret| expect(log.downcase).not_to include(secret.downcase, CGI.escape(secret).downcase) }
    lines = log.lines.select { |line| line.include?(prefix) }
    expect(lines.size).to eq(1)
    lines.sole.split(prefix).last.chomp
  end

  def continue(**)
    continue_with_google(website: 'the-shop-of-alex.example', **)
  end

  # The whole way, with what Google says.
  def line_with(**claims)
    line_of do
      continue
      token = identity_token(**claims)
      secrets.push(token)
      stub_google(token: token)
      come_back
    end
  end

  it 'has one line for each attempt the page turned back' do
    expect(line_of { continue_with_google(website: 'the shop of alex.example') }).to eq('outcome: website_unreadable')
    expect(line_of { continue(terms: nil) }).to eq('outcome: terms_missing')
    expect(line_of { continue(version: '2025-01') }).to eq('outcome: terms_changed')
    expect(line_of { continue(captcha: nil) }).to eq('outcome: captcha_missing')
    { { success: false } => 'captcha_refused', 'not json' => 'captcha_unreadable',
      { success: false, 'error-codes': ['invalid-input-secret'] } => 'captcha_keys_wrong' }.each do |answer, outcome|
      stub_captcha(answer)
      expect(line_of { continue }).to eq("outcome: #{outcome}")
    end
    stub_request(:post, WebsiteSignUpRequests::CAPTCHA_URL).to_timeout
    expect(line_of { continue }).to eq('outcome: captcha_unreachable')
  end

  it 'has one line for an attempt over the address limit' do
    5.times { continue(headers: { 'REMOTE_ADDR' => '203.0.113.9' }) }

    expect(line_of { continue(headers: { 'REMOTE_ADDR' => '203.0.113.9' }) }).to eq('outcome: too_many_attempts')
  end

  it 'has none for an attempt that went on to Google and has not come back' do
    log = logged { continue }

    expect(response.location).to start_with('https://accounts.google.com/')
    expect(log).to include('/inclamo/sign-up/google', '"website"=>"[FILTERED]"').or include('/inclamo/sign-up/google', '"website" => "[FILTERED]"')
    expect(log).not_to include(prefix)
    expect(log).not_to include('the-shop-of-alex.example')
    expect(log).not_to include(WebsiteSignUpRequests::CAPTCHA_ANSWER)
  end

  it 'has one line for each person who gets an account, or has one' do
    made = line_with
    numbers = "user: #{person.id}, account: #{Inclamo::WebsiteAccount.sole.account_id}"
    expect(made).to eq("outcome: signed_in, #{numbers}, account made")
    expect(line_with).to eq("outcome: signed_in, #{numbers}")

    person.enable_two_factor!
    person.update!(otp_required_for_login: true)
    expect(line_with).to eq("outcome: code_asked, #{numbers}")
  end

  it 'has one line for a person who is to set a second factor up first' do
    account = create(:account, enforce_mfa: true)
    member(account, email, inviter: create(:user))

    line = line_with

    expect(line).to eq("outcome: password_page, user: #{person.id}, account: #{Inclamo::WebsiteAccount.sole.account_id}, account made")
  end

  it 'has one line for each person who gets none' do
    secrets.push('alex.elsewhere', 'mailinator.com')
    expect(line_with(email: 'alex.elsewhere@shop.example')).to eq('outcome: other_mailbox')
    expect(line_with(email: 'alex.elsewhere@mailinator.com', hd: 'mailinator.com')).to eq('outcome: throw_away')
    expect(line_with(email_verified: false)).to eq('outcome: email_unverified')
    with_modified_env(INCLAMO_SIGNUP_DAILY_LIMIT: '1') do
      create(:account).then do |account|
        Inclamo::WebsiteAccount.create!(account: account, made_via: 'google', language: 'en', terms_version: '1', terms_accepted_at: Time.current)
      end
      expect(line_with).to eq('outcome: too_many_today')
    end

    allow(Inclamo::Provisioning::WebsiteInbox).to receive(:create!).and_raise(ActiveRecord::RecordNotFound, email)
    log = logged { expect(line_with).to eq('outcome: not_made') }
    expect(log).to include("[inclamo] website account not made: ActiveRecord::RecordNotFound\n")

    create(:user, email: email)
    allow_any_instance_of(User).to receive(:active_for_authentication?).and_return(false) # rubocop:disable RSpec/AnyInstance
    expect(line_with).to eq('outcome: refused')
  end

  it 'has one line for a person who gave up, came back in another browser, or after it was closed' do
    expect(line_of { continue && come_back(error: 'access_denied') }).to eq('outcome: declined')
    in_another_browser = line_of do
      continue
      reset!
      come_back
    end
    expect(in_another_browser).to eq('outcome: other_browser')
    stub_google(token: 'unused')
    closed = line_of do
      continue
      stub_google(token: identity_token)
      with_modified_env(INCLAMO_SIGNUP_GOOGLE: nil) { come_back }
    end
    expect(closed).to eq('outcome: closed')
  end
end
