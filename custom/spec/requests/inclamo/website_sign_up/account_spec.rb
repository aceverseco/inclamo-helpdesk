# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/website_sign_up_requests')

# Who gets an account from the sign-up page and who does not, once Google has
# said who they are: one example or more for each kind of person, in the order
# Inclamo::WebsiteSignUp::Admission asks about them. What the account consists
# of is in custom/spec/requests/inclamo/provisioning/website_account_spec.rb.
RSpec.describe 'Website sign-up: who gets an account', type: :request do
  include_context 'with website sign-up'

  let(:email) { GoogleSignInRequests::EMAIL }
  let(:person) { User.from_email(email) }
  let(:own_account) { Inclamo::WebsiteAccount.sole.account }
  let(:strangers_password) { 'Strangers1!' }

  def places(user)
    AccountUser.where(user_id: user.id).pluck(:account_id, :role)
  end

  def password_opens?(password, address = email)
    post '/auth/sign_in', params: { email: address, password: password }, as: :json
    response.successful?
  end

  # What the dashboard is told of the person who has just come in.
  def profile(session = dashboard_session)
    expect(session).to be_present
    get '/api/v1/profile', headers: session
    expect(response).to have_http_status(:ok)
    response.parsed_body
  end

  def expect_signed_in_to(account, page: 'dashboard')
    expect(response).to have_http_status(:found)
    expect(response.location).to eq("/app/accounts/#{account.id}/#{page}")
    expect(profile).to include('email' => email, 'account_id' => account.id)
  end

  # An account made just now opens on its setup, not on its dashboard.
  def expect_signed_in_to_new(account)
    expect_signed_in_to(account, page: 'settings/setup')
  end

  def expect_nothing_made
    expect { yield }.to not_change { made }.and not_have_enqueued_job(ActionMailer::MailDeliveryJob)
  end

  # Somebody else's website account whose administrator adds the address as an
  # agent, in the dashboard. No letter is opened.
  def invited_by_a_stranger
    other = create(:account, name: 'Not theirs')
    stranger = create(:user, account: other, role: :administrator)
    with_modified_env(SMTP_ADDRESS: 'mail.example.test', MAILER_SENDER_EMAIL: 'Helpdesk <hello@example.test>') do
      post "/api/v1/accounts/#{other.id}/agents", params: { email: email, name: 'Somebody Else', role: 'agent' },
                                                  headers: stranger.create_new_auth_token, as: :json
    end
    expect(response).to have_http_status(:success)
    other
  end

  # The same before the helpdesk asked people first: a member at once, whom
  # nobody confirmed.
  def added_by_a_stranger
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) { invited_by_a_stranger }.tap { expect(User.from_email(email)).to be_present }
  end

  describe 'a person nobody knows' do
    it 'is signed in as the administrator of an account for their website, and gets no letter' do
      expect { sign_up_with_google(page: { website: 'Example.com/shop', lang: 'uk' }, name: '  Alex Example ') }
        .not_to have_enqueued_job(ActionMailer::MailDeliveryJob)

      expect_signed_in_to_new(own_account)
      expect(person).to have_attributes(name: 'Alex Example', sign_in_count: 1, confirmed_at: be_present)
      expect(places(person)).to eq([[own_account.id, 'administrator']])
      expect(own_account).to have_attributes(name: 'example.com', locale: 'uk', limits: { 'agents' => 5 })
      expect(own_account.inboxes.sole.channel).to have_attributes(website_url: 'https://example.com')
      expect(own_account.portals.sole).to have_attributes(archived: true, default_locale: 'uk')
      expect(Inclamo::SiteMove.sole).to be_waiting.and have_attributes(account_id: own_account.id, asked_by: person)
    end

    it 'is given one without a website the same, named after them, and nothing asks for a site' do
      sign_up_with_google(page: { website: nil, no_website: '1', lang: 'uk' }, name: 'Олена Коваленко')

      expect_signed_in_to_new(own_account)
      expect(own_account).to have_attributes(name: 'Олена Коваленко', locale: 'uk', limits: { 'agents' => 5 })
      expect(own_account.inboxes.sole.channel).to have_attributes(website_url: ProvisioningRequests::HELPDESK_URL)
      expect(own_account.portals.sole).to have_attributes(archived: true, default_locale: 'uk')
      expect(Inclamo::SiteMove.sole).to have_attributes(account_id: own_account.id, asked_at: nil, last_asked: [])
    end

    it 'leaves a record of the way, the terms and when they were accepted' do
      freeze_time do
        continue_with_google
        accepted = Time.current
        travel(5.minutes)
        stub_google(token: identity_token)
        come_back

        expect(Inclamo::WebsiteAccount.sole)
          .to have_attributes(user_id: person.id, made_via: 'google', language: 'en', terms_version: '2026-12', terms_accepted_at: accepted)
      end
    end

    it 'gets one with an address of a Workspace Google names' do
      sign_up_with_google(email: 'sam@workspace.example.test', hd: 'workspace.example.test')

      expect(own_account.users.sole.email).to eq('sam@workspace.example.test')
      expect(dashboard_session).to be_present
    end

    it 'goes by the part of their email before the @ when Google gives no name that reads, or the email for one' do
      sign_up_with_google(name: nil)
      expect(person.name).to eq(email.split('@').first)

      reset!
      sign_up_with_google(email: 'sam@gmail.com', name: ['Sam'])
      expect(User.from_email('sam@gmail.com').name).to eq('sam')

      reset!
      sign_up_with_google(email: 'kim@gmail.com', name: 'kim@gmail.com')
      expect(User.from_email('kim@gmail.com').name).to eq('kim')
    end

    it 'comes in from the login page afterwards' do
      sign_up_with_google
      account = own_account
      reset!

      travel_to(1.month.from_now) { expect { sign_in_with_google }.not_to(change { made }) }

      expect(response.location).to eq("/app/accounts/#{account.id}/dashboard")
    end
  end

  describe 'an address on a mail service Google does not run' do
    let(:email) { 'info@shop.com' }

    it 'gets nothing, though Google calls it verified, in the same words whether or not a user has it' do
      expect_nothing_made { sign_up_with_google(email: email) }
      expect_sign_up_page('other-mailbox')

      member(create(:account), email)
      before = stored(person)
      expect_nothing_made { sign_up_with_google(email: email, hd: ' ') }
      expect_sign_up_page('other-mailbox')
      expect(stored(person)).to eq(before)
    end

    it 'is nobody\'s here when the store app names it later: only the person the app named comes in' do
      sign_up_with_google(email: email)
      expect(User.from_email(email)).to be_nil

      provision(admin: { email: email, name: 'Shop Owner' })
      link = response.parsed_body
      account = provisioned.account

      expect(link.to_s).to include('reset_password_token')
      expect(person).to have_attributes(name: 'Shop Owner', tokens: be_blank, sign_in_count: 0)
      expect(User.where(email: email).count).to eq(1)
      expect(places(person)).to eq([[account.id, 'administrator']])
      expect(Inclamo::WebsiteAccount.count).to eq(0)

      # Whoever made the attempt tries both ways again.
      sign_up_with_google(email: email)
      expect_sign_up_page('other-mailbox')
      sign_in_with_google(email: email)
      expect_login_page('google-other-mailbox')
      expect(person.reload.tokens).to be_blank
      expect(places(person)).to eq([[account.id, 'administrator']])
    end
  end

  describe 'a person who has an account of their own' do
    it 'is signed in to the store\'s account the app made, and nothing is made or changed' do
      provision(admin: { email: email })
      person.update!(password: 'OwnPassword1!')

      expect_nothing_made { sign_up_with_google(page: { website: 'another.example' }) }

      expect_signed_in_to(provisioned.account)
      expect(places(person)).to eq([[provisioned.account_id, 'administrator']])
      expect(person.name).to eq('Alex Example')
      expect(password_opens?('OwnPassword1!')).to be(true)
    end

    it 'gets no second one for another website' do
      sign_up_with_google
      account = own_account
      reset!

      expect_nothing_made { sign_up_with_google(page: { website: 'another.example' }) }

      expect_signed_in_to(account)
      expect(account.reload.name).to eq('example.com')
    end

    it 'is signed in to it also when they last worked in one they were invited to' do
      sign_up_with_google
      invited = create(:account_user, user: person, account: create(:account), role: :agent, inviter: create(:user), active_at: 1.minute.ago)
      AccountUser.find_by!(user: person, account: own_account).update!(active_at: 1.hour.ago)

      sign_up_with_google

      expect_signed_in_to(own_account)
      expect(places(person)).to contain_exactly([own_account.id, 'administrator'], [invited.account_id, 'agent'])
    end

    it 'is signed in on a day whose number is reached, and with an address that would get no account' do
      sign_up_with_google
      allow_any_instance_of(Account::SignUpEmailValidationService) # rubocop:disable RSpec/AnyInstance
        .to receive(:perform).and_raise(CustomExceptions::Account::InvalidEmail.new({ domain_blocked: true }))

      with_modified_env(INCLAMO_SIGNUP_DAILY_LIMIT: '1') { sign_up_with_google }

      expect_signed_in_to(own_account)
    end
  end

  describe 'a person who was only invited somewhere, or is in no account' do
    it 'gets their own while an invitation of a stranger\'s waits for them, which waits on' do
      other = invited_by_a_stranger

      expect { sign_up_with_google }.to change(Account, :count).by(1).and change(User, :count).by(1)

      expect_signed_in_to_new(own_account)
      expect(places(person)).to eq([[own_account.id, 'administrator']])
      expect(Inclamo::Invitation.waiting.pluck(:account_id, :email)).to eq([[other.id, email]])
    end

    it 'gets their own and sees it first, when a stranger added the address and nobody opened a letter' do
      other = added_by_a_stranger
      person.update!(password: strangers_password)
      session = person.create_new_auth_token

      expect { sign_up_with_google }.to change(Account, :count).by(1).and not_change(User, :count)

      expect_signed_in_to_new(own_account)
      expect(places(person)).to contain_exactly([other.id, 'agent'], [own_account.id, 'administrator'])
      expect(person.reload).to be_confirmed
      expect(password_opens?(strangers_password)).to be(false)
      get '/api/v1/profile', headers: session
      expect(response).to have_http_status(:unauthorized)
    end

    it 'gets their own when they work in the store that invited them, and keeps their place there' do
      store = store_account
      user = member(store, email, inviter: store.administrators.first)
      AccountUser.find_by!(user: user).update!(active_at: 1.hour.ago)

      expect { sign_up_with_google }.to change(Account, :count).by(1).and not_change(User, :count)

      expect_signed_in_to_new(own_account)
      expect(places(user)).to contain_exactly([store.id, 'agent'], [own_account.id, 'administrator'])
      expect(password_opens?('Password1!')).to be(true)
    end

    it 'gets one when a stranger registered the address, and leaves the account made then' do
      user = create(:user, email: email, password: strangers_password, skip_confirmation: false)
      theirs = create(:account_user, user: user, account: create(:account), role: :administrator).account

      sign_up_with_google

      expect_signed_in_to_new(own_account)
      expect(places(user)).to eq([[own_account.id, 'administrator']])
      expect(Account.exists?(theirs.id)).to be(true)
      expect(password_opens?(strangers_password)).to be(false)
    end

    it 'gets one when they are a user of no account' do
      user = create(:user, email: email, name: 'Their Own Name')

      expect { sign_up_with_google }.not_to change(User, :count)

      expect_signed_in_to_new(own_account)
      expect(user.reload.name).to eq('Their Own Name')
    end

    it 'makes no second one at the second press' do
      invited_by_a_stranger
      sign_up_with_google
      account = own_account

      expect_nothing_made { sign_up_with_google }

      expect_signed_in_to(account)
    end
  end

  describe 'a person who is asked for a second factor' do
    def session_headers
      response.headers.slice('access-token', 'client', 'uid', 'expiry', 'token-type')
    end

    it 'is in their own account after they set a password and one, when the account that added them requires it' do
      other = added_by_a_stranger
      other.update!(enforce_mfa: true)

      expect { sign_up_with_google }.to change(Account, :count).by(1)

      expect(dashboard_session).to be_nil
      expect(response.location).to start_with("#{ProvisioningRequests::HELPDESK_URL}/app/auth/password/edit?reset_password_token=")
      token = Rack::Utils.parse_query(URI.parse(response.location).query).fetch('reset_password_token')
      put '/auth/password', params: { reset_password_token: token, password: 'OwnPassword1!', password_confirmation: 'OwnPassword1!' }, as: :json
      post '/auth/sign_in', params: { email: email, password: 'OwnPassword1!' }, as: :json
      expect(response).to have_http_status(:partial_content)
      setup = response.parsed_body.fetch('mfa_setup_token')
      post '/auth/sign_in', params: { mfa_setup_token: setup, otp_code: person.reload.current_otp }, as: :json
      expect(response).to have_http_status(:ok)

      expect(profile(session_headers)['account_id']).to eq(own_account.id)
      expect(places(person)).to contain_exactly([other.id, 'agent'], [own_account.id, 'administrator'])
    end

    it 'is in their own account after the code, when they have one already' do
      user = member(create(:account), email, inviter: create(:user))
      AccountUser.find_by!(user: user).update!(active_at: 1.hour.ago)
      user.enable_two_factor!
      user.update!(otp_required_for_login: true)

      expect { sign_up_with_google }.to change(Account, :count).by(1)

      expect(dashboard_session).to be_nil
      page, fragment = response.location.split('#')
      expect(page).to eq("/app/login?locale=en&redirect_url=settings%2Fsetup&sso_account_id=#{own_account.id}")
      token = Rack::Utils.parse_query(fragment).fetch('mfa_token')
      post '/auth/sign_in', params: { mfa_token: token, otp_code: user.current_otp }, as: :json
      expect(profile(session_headers)['account_id']).to eq(own_account.id)
    end
  end

  describe 'a person who gets none' do
    it 'is one the login page would refuse: they are back there, and nothing of them is changed' do
      user = member(create(:account), email, inviter: create(:user))
      before = stored(user)
      allow_any_instance_of(User).to receive(:active_for_authentication?).and_return(false) # rubocop:disable RSpec/AnyInstance

      expect_nothing_made { sign_up_with_google }

      expect_login_page('google-failed', locale: 'en')
      expect(stored(user)).to eq(before)
    end

    it 'has an address of a throw-away service, or of a domain the operator blocked' do
      expect_nothing_made { sign_up_with_google(email: 'alex@mailinator.com', hd: 'mailinator.com') }
      expect_sign_up_page('throw-away')

      allow(GlobalConfigService).to receive(:load).and_call_original
      allow(GlobalConfigService).to receive(:load).with('BLOCKED_EMAIL_DOMAINS', '').and_return("blocked.example.test\nother.example.test")
      expect_nothing_made { sign_up_with_google(email: 'alex@blocked.example.test', hd: 'blocked.example.test') }
      expect_sign_up_page('throw-away')
    end

    it 'gave up on Google\'s page: they are back on ours, which says nothing' do
      expect_nothing_made { continue_with_google && come_back(error: 'access_denied') }

      expect_sign_up_page(nil)
    end

    it 'comes back from Google in a way that is not taken, and is told to try again' do
      expect_nothing_made { sign_up_with_google(email_verified: false) }
      expect_sign_up_page('failed')

      continue_with_google(lang: 'uk')
      stub_request(:post, GoogleSignInRequests::TOKEN_URL).to_timeout
      expect_nothing_made { come_back }
      expect_sign_up_page('failed', lang: 'uk')

      continue_with_google
      stub_google(token: identity_token)
      reset!
      expect_nothing_made { come_back }
      expect_sign_up_page('failed')
    end

    it 'comes back after the operator closed it: they are on the login page' do
      continue_with_google(lang: 'uk')
      stub_google(token: identity_token)

      expect_nothing_made { with_modified_env(INCLAMO_SIGNUP_GOOGLE: nil) { come_back } }

      expect_login_page('google-failed', locale: 'uk')
    end

    it 'meets a failure half-way: nothing is left, and the next attempt makes all' do
      user = create(:user, email: email, password: strangers_password, skip_confirmation: false)
      before = stored(user)
      allow(Inclamo::Provisioning::WebsiteInbox).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, 'gone')

      expect_nothing_made { sign_up_with_google }
      expect_sign_up_page('failed')
      expect(stored(user)).to eq(before)

      allow(Inclamo::Provisioning::WebsiteInbox).to receive(:create!).and_call_original
      sign_up_with_google
      expect_signed_in_to_new(own_account)
    end
  end

  describe 'the day\'s number' do
    let(:webhook) { 'https://chat.example.test/hook' }
    let!(:alarm) { stub_request(:post, webhook) }

    around do |example|
      with_modified_env(INCLAMO_SIGNUP_DAILY_LIMIT: '2', ALERT_WEBHOOK_URL: webhook) { example.run }
    end

    before do
      # Midday, so an example is within one day.
      travel_to(Time.now.utc.beginning_of_day + 12.hours)
      allow(Rails.logger).to receive(:error)
    end

    after { Redis::Alfred.delete('INCLAMO_OPERATOR_ALARM::website_sign_up_day') }

    def sign_up_as(name)
      reset!
      sign_up_with_google(email: "#{name}@gmail.com")
    end

    it 'stops the next person, who is told to come back, and tells the operator once' do
      2.times { |number| sign_up_as("person-#{number}") }
      expect(dashboard_session).to be_present

      2.times do |number|
        expect_nothing_made { sign_up_as("late-#{number}") }
        expect_sign_up_page('too-many-today')
      end

      expect(alarm.with { |request| JSON.parse(request.body)['text'].include?('2 accounts were made today') }).to have_been_requested.once
      expect(Rails.logger).to have_received(:error).with(/\[inclamo alarm\] website_sign_up_day: .* \(posted\)\z/).once
      expect(Rails.logger).to have_received(:error).with(/\[inclamo alarm\] website_sign_up_day: .* \(posted_before\)\z/).once
    end

    it 'does not keep anybody from signing in' do
      2.times { |number| sign_up_as("person-#{number}") }
      reset!

      sign_in_with_google(email: 'person-0@gmail.com')
      expect(dashboard_session).to be_present
      reset!
      sign_up_as('person-1')
      expect(dashboard_session).to be_present
      expect(alarm).not_to have_been_requested
    end

    it 'is another one the next day, with an alarm of its own' do
      2.times { |number| sign_up_as("person-#{number}") }
      sign_up_as('late')
      expect(alarm).to have_been_requested.once

      # The alarm keeps quiet until the day ends, which Redis counts by its own clock.
      expect(Redis::Alfred.ttl('INCLAMO_OPERATOR_ALARM::website_sign_up_day')).to be_between(1, 12.hours.to_i)
      travel_to(Time.now.utc.end_of_day + 1.minute)
      sign_up_as('late')
      expect(dashboard_session).to be_present
    end

    it 'does not count the accounts the operator makes' do
      3.times do |number|
        Inclamo::Provisioning::WebsiteAccountForProvedEmail
          .new(email: "team-#{number}@example.test", website_url: "https://team-#{number}.example", language: 'en', made_via: 'operator').call
      end

      sign_up_as('person')

      expect(dashboard_session).to be_present
    end

    it 'is said to the person also when the chat does not answer or there is none' do
      2.times { |number| sign_up_as("person-#{number}") }
      stub_request(:post, webhook).to_timeout
      sign_up_as('late')
      expect_sign_up_page('too-many-today')

      with_modified_env(ALERT_WEBHOOK_URL: nil) { sign_up_as('later') }
      expect_sign_up_page('too-many-today')
      expect(Rails.logger).to have_received(:error).with(/\[inclamo alarm\] website_sign_up_day: .* \(no_webhook\)\z/).once
    end

    it 'is fifty unless the operator says another' do
      sign_up_as('first')
      row = Inclamo::WebsiteAccount.sole.attributes.except('id', 'account_id')
      accounts = Array.new(48) { create(:account) }
      Inclamo::WebsiteAccount.insert_all(accounts.map { |account| row.merge('account_id' => account.id) }) # rubocop:disable Rails/SkipsModelValidations

      with_modified_env(INCLAMO_SIGNUP_DAILY_LIMIT: nil) do
        sign_up_as('fiftieth')
        expect(dashboard_session).to be_present
        sign_up_as('fifty-first')
        expect_sign_up_page('too-many-today')
      end
    end
  end

  describe 'two tabs of one browser' do
    it 'both end in the one account, whichever comes back first' do
      tabs = Array.new(2) do |number|
        continue_with_google(website: "tab-#{number}.example")
        asked
      end

      landed = tabs.reverse.map do |tab|
        @asked = tab
        stub_google(token: identity_token)
        come_back
        expect(dashboard_session).to be_present
        response.location
      end

      expect(landed).to eq(%w[settings/setup dashboard].map { |page| "/app/accounts/#{own_account.id}/#{page}" })
      expect(User.where(email: email).count).to eq(1)
    end
  end

  describe 'the login page' do
    it 'sends a person without an account to the sign-up page, and makes nothing' do
      expect_nothing_made { sign_in_with_google }
      expect_sign_up_page('no-account', lang: nil)

      create(:user, email: email)
      expect_nothing_made { sign_in_with_google }
      expect_sign_up_page('no-account', lang: nil)
    end

    it 'keeps them while sign-up is closed' do
      with_modified_env(INCLAMO_SIGNUP_GOOGLE: nil) { expect_nothing_made { sign_in_with_google } }

      expect_login_page('google-no-account')
    end

    it 'says itself what stops anybody else' do
      sign_in_with_google(email: 'info@shop.com')
      expect_login_page('google-other-mailbox')
      sign_in_with_google(email_verified: false)
      expect_login_page('google-failed')
    end

    it 'links to the page only while it is open' do
      controller = DashboardController.new

      controller.send(:set_global_config)
      expect(controller.instance_variable_get(:@global_config)).to include('INCLAMO_WEBSITE_SIGN_UP' => true, 'ENABLE_ACCOUNT_SIGNUP' => false)
      with_modified_env(INCLAMO_SIGNUP_GOOGLE: nil) { controller.send(:set_global_config) }
      expect(controller.instance_variable_get(:@global_config)).to include('INCLAMO_WEBSITE_SIGN_UP' => false, 'ENABLE_ACCOUNT_SIGNUP' => false)
    end
  end
end
