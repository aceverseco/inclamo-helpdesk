# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/google_sign_in_requests')

# The operator finds what became of an attempt in the web process's log: one
# line for each that came back from Google, with the outcome and the numbers
# of the user and the account, and nothing personal or secret in any line.
RSpec.describe 'Sign-in with Google: the log', type: :request do
  include_context 'with sign-in with Google'

  let(:account) { store_account }
  let(:prefix) { '[inclamo google sign-in] ' }

  # What must be in no line, whatever the outcome: gathered as the attempts go.
  let(:secrets) { [GoogleSignInRequests::EMAIL, 'alex.example', 'Alex Example', GoogleSignInRequests::CODE, GoogleSignInRequests::CLIENT_SECRET] }

  def user_with_email(**)
    member(account, GoogleSignInRequests::EMAIL, name: 'Alex Example', **)
  end

  # One attempt in a new browser, from the button on; the block answers for
  # Google and comes back. The one line it left.
  def line_of
    reset!
    log = logged do
      press_button
      yield
    end
    secrets.push(*asked.values_at('state', 'nonce'), *Rack::Utils.parse_query(URI.parse(response.location).query).except('error').values,
                 URI.parse(response.location).fragment)
    secrets.concat(dashboard_session.values_at('access-token', 'client')) if dashboard_session
    secrets.compact.each { |secret| expect(log.downcase).not_to include(secret.downcase, CGI.escape(secret).downcase) }
    lines = log.lines.select { |line| line.include?(prefix) }
    expect(lines.size).to eq(1)
    lines.sole.split(prefix).last.chomp
  end

  def line_with(**claims)
    line_of do
      token = identity_token(**claims)
      secrets.push(token)
      stub_google(token: token)
      come_back
    end
  end

  it 'has one line for each way in, with the user and the account' do
    user = user_with_email
    numbers = "user: #{user.id}, account: #{account.id}"
    expect(line_with).to eq("outcome: signed_in, #{numbers}")

    account.update!(enforce_mfa: true)
    expect(line_with).to eq("outcome: password_page, #{numbers}")

    user.reload.enable_two_factor!
    user.update!(otp_required_for_login: true)
    expect(line_with).to eq("outcome: code_asked, #{numbers}")

    allow_any_instance_of(User).to receive(:active_for_authentication?).and_return(false) # rubocop:disable RSpec/AnyInstance
    expect(line_with).to eq("outcome: refused, #{numbers}")
  end

  it 'has one line for an email that has no place here, with the user when there is one' do
    expect(line_with).to eq('outcome: no_account')
    expect(line_with(email: 'alex.example@example.test')).to eq('outcome: other_mailbox')

    user = create(:user, email: GoogleSignInRequests::EMAIL)
    expect(line_with).to eq("outcome: no_account, user: #{user.id}")
  end

  it 'says of a user who was made safe which accounts they left' do
    user = user_with_email(skip_confirmation: false)
    own = create(:account_user, user: user, account: create(:account)).account

    expect(line_with).to eq("outcome: signed_in, user: #{user.id}, account: #{account.id}, made safe, accounts left: #{own.id}")
  end

  it 'has one line for each answer of Google\'s that is not taken' do
    user_with_email
    { wrong_issuer: { iss: 'https://accounts.example.test' }, wrong_audience: { aud: 'another-client' }, token_expired: { exp: 1 },
      wrong_nonce: { nonce: 'another' }, email_unverified: { email_verified: false }, email_unreadable: { email: 'alex.example' } }
      .each { |outcome, claims| expect(line_with(**claims)).to eq("outcome: #{outcome}") }

    expect(line_of { stub_google(status: 400, body: { error: 'invalid_grant', login_hint: GoogleSignInRequests::EMAIL }.to_json) && come_back })
      .to eq('outcome: google_refused')
    expect(line_of { stub_request(:post, GoogleSignInRequests::TOKEN_URL).to_timeout && come_back }).to eq('outcome: google_unreachable')
    expect(line_of { stub_google(body: GoogleSignInRequests::EMAIL) && come_back }).to eq('outcome: answer_unreadable')
  end

  it 'has one line for an attempt the person gave up, or that is not this browser\'s' do
    expect(line_of { come_back(error: 'access_denied') }).to eq('outcome: declined')
    expect(line_of { come_back(state: SecureRandom.urlsafe_base64(32), code: GoogleSignInRequests::CODE) }).to eq('outcome: attempt_unknown')
    in_another_browser = line_of do
      reset!
      come_back
    end
    expect(in_another_browser).to eq('outcome: other_browser')
  end

  it 'hides the Workspace Google adds to the address it sends the person back to' do
    log = logged do
      press_button
      come_back(error: 'access_denied', hd: 'workspace.example.test', authuser: '0')
    end

    expect(log).to include('hd=[FILTERED]', 'state=[FILTERED]')
    expect(log).not_to include('workspace.example.test')
  end

  it 'has no line for an attempt that did not come back' do
    expect(logged { press_button }).not_to include(prefix)
  end
end
