# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/sign_up_by_email_requests')

# The link of a sign-up letter: the page it opens, the account made once its
# button is pressed, and everything that can happen in between. What the
# account consists of is in
# custom/spec/requests/inclamo/provisioning/website_account_spec.rb.
RSpec.describe 'Website sign-up: the link in the letter', type: :request do
  include_context 'with sign-up by e-mail'

  let(:email) { 'alex@example.test' }
  let(:person) { User.from_email(email) }
  let(:own_account) { Inclamo::WebsiteAccount.sole.account }
  let(:password) { SignUpByEmailRequests::PASSWORD }
  let(:strangers_password) { 'Strangers1!' }

  def places(user = person)
    AccountUser.where(user_id: user.id).pluck(:account_id, :role)
  end

  def password_opens?(password, address = email)
    post '/auth/sign_in', params: { email: address, password: password }, as: :json
    response.successful?
  end

  def expect_signed_in_to(account, page: 'dashboard')
    expect(response).to have_attributes(status: 302, location: "/app/accounts/#{account.id}/#{page}")
    session = dashboard_session
    expect(session).to be_present
    get '/api/v1/profile', headers: session
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('email' => email, 'account_id' => account.id)
  end

  # An account made just now opens on its setup, not on its dashboard.
  def expect_signed_in_to_new(account)
    expect_signed_in_to(account, page: 'settings/setup')
  end

  # The letter's page again, with a line, nobody signed in and nothing made.
  def expect_shown_again(line)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(said).to eq(line)
    expect(dashboard_session).to be_nil
  end

  # The line above the button.
  def accepted_by_the_button
    document.at_css('#sign-up-terms')
  end

  def expect_not_kept_by_the_browser
    expect(response.headers['Cache-Control']).to eq('no-store')
    expect(response.headers['Referrer-Policy']).to eq('no-referrer')
  end

  # The link of a letter asked for while forms need their page's token.
  def link_for_with_token
    open_page
    token = document.at_css("[name='authenticity_token']")['value']
    post SignUpByEmailRequests::ASK, params: { authenticity_token: token, 'h-captcha-response' => 'answer',
                                               sign_up: { website: 'example.com', terms: '1', terms_version: '2026-12', email: email } }
    send_letters
    link_in(letters.last)
  end

  # Somebody else's account whose administrator adds the address as an agent, in
  # the dashboard. The invitation is not opened.
  def invited_by_a_stranger
    other = create(:account, name: 'Not theirs')
    stranger = create(:user, account: other, role: :administrator)
    post "/api/v1/accounts/#{other.id}/agents", params: { email: email, name: 'Somebody Else', role: 'agent' },
                                                headers: stranger.create_new_auth_token, as: :json
    expect(response).to have_http_status(:success)
    other
  end

  # The same before the helpdesk asked people first: a member at once, whom
  # nobody confirmed.
  def added_by_a_stranger
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) { invited_by_a_stranger }.tap { expect(User.from_email(email)).to be_present }
  end

  describe 'opened' do
    it 'shows a page that names the website and the e-mail and asks for a name and a password, and makes nothing however often' do
      link = link_for(website: 'Example.com/shop')

      expect { 3.times { open_link(link) } }.not_to(change { made })

      expect(response).to have_http_status(:ok)
      expect_not_kept_by_the_browser
      expect(document.at_css('html')['lang']).to eq('en')
      expect(document.at_css('h1').text).to eq('Create your Inclamo Helpdesk account')
      expect(document.at_css('#sign_up_website').to_h).to include('value' => 'https://example.com', 'readonly' => 'readonly')
      expect(document.at_css('#sign_up_email').to_h).to include('value' => email, 'readonly' => 'readonly', 'autocomplete' => 'username')
      expect(document.at_css('#sign_up_name').to_h).to include('required' => 'required', 'maxlength' => '255', 'autocomplete' => 'name')
      expect(document.at_css('#sign_up_name')['value']).to be_nil
      expect(document.at_css("##{document.at_css('#sign_up_name')['aria-describedby']}").text).to eq('Visitors see it in the chat.')
      expect(document.at_css('#sign_up_password').to_h).to include('type' => 'password', 'autocomplete' => 'new-password')
      expect(document.at_css('main button').text).to eq('Create account')
      expect(said).to be_nil
      expect(response.body).not_to match(/chatwoot/i)
      expect(document.css('link, script, img, iframe').filter_map { |one| one['href'] || one['src'] }.grep(%r{\Ahttps?://})).to be_empty
    end

    it 'says that the button accepts the terms and the privacy policy, and links to both and nowhere else' do
      open_link(link_for)

      expect(accepted_by_the_button.text.squish).to eq('By pressing “Create account” you accept the terms and the privacy policy.')
      expect(document.css('a').map { |link| [link.text, link['href'], link['target']] })
        .to eq([['the terms', 'https://terms.example.test/website', '_blank'],
                ['the privacy policy', 'https://terms.example.test/privacy', '_blank']])
      expect(document.at_css("[name='sign_up[terms_version]']")['value']).to eq('2026-12')

      open_link(link_for(lang: 'uk'))
      expect(accepted_by_the_button.text.squish).to eq('Натискаючи «Створити акаунт», ви приймаєте умови використання та політику конфіденційності.')
    end

    it 'names a website in another alphabet as the person wrote it, and so does the account' do
      link = link_for(website: 'Магазин.укр/каталог')

      open_link(link)
      expect(document.at_css('#sign_up_website')['value']).to eq('https://магазин.укр')
      choose_password(link)

      expect_signed_in_to_new(own_account)
      expect(own_account.name).to eq('магазин.укр')
      expect(own_account.inboxes.sole.channel.website_url).to eq('https://xn--80aairftm.xn--j1amh')
    end

    it 'names no website for a person without one, and their account is named after them' do
      link = link_for(website: nil, no_website: '1')

      open_link(link)
      expect(response).to have_http_status(:ok)
      expect(document.css('main label').map(&:text)).to eq(['Your email', 'Your name', 'Password'])
      choose_password(link)

      expect_signed_in_to_new(own_account)
      expect(own_account.name).to eq('Alex Example')
      expect(own_account.inboxes.sole.channel.website_url).to eq(ProvisioningRequests::HELPDESK_URL)
      expect(Inclamo::SiteMove.sole).to have_attributes(account_id: own_account.id, asked_at: nil)
    end

    it 'is in the language the person asked in, whatever their browser prefers' do
      link = link_for(lang: 'uk')

      get URI.parse(link).path, headers: { 'Accept-Language' => 'en' }

      expect(document.at_css('html')['lang']).to eq('uk')
      expect(document.css('main label').map(&:text)).to eq(['Ваш сайт', 'Ваша пошта', 'Ваше ім’я', 'Пароль'])
      expect(document.at_css('#sign-up-name-hint').text).to eq('Його бачать відвідувачі в чаті.')
      expect(document.at_css('main button').text).to eq('Створити акаунт')
    end

    it 'is answered nothing when a program only asks whether it is there, and works afterwards' do
      link = link_for

      expect { head URI.parse(link).path }.not_to(change { made })
      expect(response).to have_http_status(:no_content)
      choose_password(link)

      expect_signed_in_to_new(own_account)
    end

    it 'leads back to the sign-up page when it is a day old, forged or cut off' do
      link = link_for

      travel_to(25.hours.from_now) do
        open_link(link)
        expect_sign_up_page('old-link', lang: nil)
        expect { choose_password(link) }.not_to(change { made })
        expect_sign_up_page('old-link', lang: nil)
      end
      ["#{link}x", link.chop, link.sub(secret_of(link), SecureRandom.urlsafe_base64(32)), "#{link.sub(secret_of(link), '')}*"].each do |other|
        open_link(other)
        expect_sign_up_page('old-link', lang: nil)
        expect_not_kept_by_the_browser
        expect { choose_password(other) }.not_to(change { made })
        expect_sign_up_page('old-link', lang: nil)
      end
      get SignUpByEmailRequests::CONFIRM
      expect_sign_up_page('old-link', lang: nil)

      open_page(notice: 'old-link')
      expect(said).to eq('This link no longer works. Please start again.')
      open_page(notice: 'old-link', lang: 'uk')
      expect(said).to eq('Це посилання вже не діє. Почніть, будь ласка, спочатку.')
    end
  end

  describe 'a new person who sets a password' do
    it 'is signed in as the administrator of an account for their website, and later signs in with that password' do
      expect { sign_up_by_email(website: 'Example.com/shop', lang: 'uk') }.to change(User, :count).by(1)

      expect_not_kept_by_the_browser
      expect_signed_in_to_new(own_account)
      expect(person).to have_attributes(name: 'Alex Example', sign_in_count: 1, confirmed_at: be_present)
      expect(places).to eq([[own_account.id, 'administrator']])
      expect(own_account).to have_attributes(name: 'example.com', locale: 'uk', limits: { 'agents' => 5 })
      expect(own_account.inboxes.sole.channel).to have_attributes(website_url: 'https://example.com')
      expect(password_opens?(password)).to be(true)
      expect(password_opens?('Password1!')).to be(false)
    end

    it 'has the terms the letter\'s page showed in the record, accepted by the press there and not by the request' do
      freeze_time do
        link = link_for
        travel(3.hours)
        with_modified_env(INCLAMO_SIGNUP_TERMS_VERSION: '2027-01') do
          open_link(link)
          travel(2.minutes)
          choose_password(link, version: document.at_css("[name='sign_up[terms_version]']")['value'])
        end

        expect(Inclamo::WebsiteAccount.sole)
          .to have_attributes(user_id: person.id, made_via: 'email', language: 'en', terms_version: '2027-01', terms_accepted_at: Time.current)
      end
    end

    it 'accepts nothing for terms the page did not show, and is shown the current ones' do
      link = link_for

      with_modified_env(INCLAMO_SIGNUP_TERMS_VERSION: '2027-01', INCLAMO_SIGNUP_TERMS_URL: 'https://terms.example.test/newer') do
        ['2026-12', nil, ''].each do |version|
          expect { choose_password(link, version: version) }.not_to(change { made })
          expect_shown_again('The terms have changed. Please read them and accept them again.')
          expect(document.at_css("[name='sign_up[terms_version]']")['value']).to eq('2027-01')
          expect(accepted_by_the_button.at_css('a')['href']).to eq('https://terms.example.test/newer')
        end

        choose_password(link, version: '2027-01')
      end
      expect_signed_in_to_new(own_account)
    end

    it 'leads to the terms and the privacy policy in the language they signed up in' do
      ukrainian = ['https://terms.example.test/uk/website', 'https://terms.example.test/uk/privacy']
      link = link_for(lang: 'uk')

      with_modified_env(INCLAMO_SIGNUP_TERMS_URL_UK: ukrainian.first, INCLAMO_SIGNUP_PRIVACY_URL_UK: ukrainian.last) { open_link(link) }
      expect(accepted_by_the_button.css('a').pluck('href')).to eq(ukrainian)
    end

    it 'is told what a refused password lacks, and the next one on the same page works' do
      link = link_for
      refused = {
        'password' => 'a capital letter (A-Z), a digit, a sign such as ! or -',
        'Ab1!' => '6 to 128 characters',
        "#{'Aa1!' * 32}x" => '6 to 128 characters',
        'Пароль1!' => 'a capital letter (A-Z), a small letter (a-z), only Latin letters, digits and signs',
        '' => '6 to 128 characters, a capital letter (A-Z), a small letter (a-z), a digit, a sign such as ! or -'
      }

      refused.each do |word, lacking|
        expect { choose_password(link, word) }.not_to(change { made })
        expect_shown_again("This password cannot be used. It has to have: #{lacking}.")
        expect(document.at_css("[name='sign_up[secret]']")['value']).to eq(secret_of(link))
        expect(document.at_css('#sign_up_password')['aria-invalid']).to eq('true')
        expect(document.at_css('#sign_up_password')['value']).to be_nil
      end

      choose_password(link)
      expect_signed_in_to_new(own_account)
    end

    it 'costs the helpdesk no hash with a password that is too weak by its form' do
      link = link_for
      allow(BCrypt::Password).to receive(:create).and_call_original

      ['password', 'Ab1!', 'Пароль1!', ''].each { |word| choose_password(link, word) }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(BCrypt::Password).not_to have_received(:create)
    end

    it 'is told so in the language of the page' do
      choose_password(link_for(lang: 'uk'), 'password1!')

      expect_shown_again('Цей пароль не підходить. У ньому мають бути: велика латинська літера (A-Z).')
    end

    it 'takes nothing from fields that are not what the page sends' do
      link = link_for

      [{}, { sign_up: 'secret' }, { sign_up: { secret: [secret_of(link)], password: password } }].each do |params|
        expect { post SignUpByEmailRequests::CONFIRM, params: params }.not_to(change { made })
        expect_sign_up_page('old-link', lang: nil)
      end
      [{ name: ['Alex'], password: password }, { name: 'Alex', password: [password] }].each do |list|
        form = { secret: secret_of(link), terms_version: '2026-12' }.merge(list)
        expect { post SignUpByEmailRequests::CONFIRM, params: { sign_up: form } }.not_to(change { made })
        expect(response).to have_http_status(:unprocessable_entity)
      end
    end

    it 'meets a failure half-way: nothing is left, and the same link makes all' do
      link = link_for
      allow(Inclamo::Provisioning::WebsiteInbox).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, 'gone')

      expect { choose_password(link) }.not_to(change { made })
      expect_shown_again('That did not work. Please try again.')

      allow(Inclamo::Provisioning::WebsiteInbox).to receive(:create!).and_call_original
      choose_password(link)
      expect_signed_in_to_new(own_account)
    end

    it 'sends the page\'s form, which a browser marks as from nowhere, with the token of their visit' do
      previous = [ActionController::Base.allow_forgery_protection, ActionController::Base.forgery_protection_origin_check]
      ActionController::Base.allow_forgery_protection = ActionController::Base.forgery_protection_origin_check = true
      link = link_for_with_token
      form = { secret: secret_of(link), terms_version: '2026-12', name: 'Alex Example', password: password }

      expect { post SignUpByEmailRequests::CONFIRM, params: { sign_up: form }, headers: { 'HTTP_ORIGIN' => 'null' } }.not_to(change { made })
      expect_shown_again('That did not work. Please try again.')
      token = document.at_css("[name='authenticity_token']")['value']
      post SignUpByEmailRequests::CONFIRM, params: { authenticity_token: token, sign_up: form }, headers: { 'HTTP_ORIGIN' => 'null' }

      expect(response.location).to eq("/app/accounts/#{own_account.id}/settings/setup")
    ensure
      ActionController::Base.allow_forgery_protection, ActionController::Base.forgery_protection_origin_check = previous
    end
  end

  it 'makes the account of a person whom an invitation waits for, and it waits on' do
    other = invited_by_a_stranger

    expect { sign_up_by_email }.to change(Account, :count).by(1).and change(User, :count).by(1)

    expect_signed_in_to_new(own_account)
    expect(places).to eq([[own_account.id, 'administrator']])
    expect(Inclamo::Invitation.waiting.pluck(:account_id, :email)).to eq([[other.id, email]])
  end

  describe 'a person whose address somebody added, and who opened no letter of theirs' do
    # What the stranger could have set through the letter they had sent.
    def held_by_a_stranger
      person = User.from_email(email)
      person.update!(password: strangers_password)
      person.create_new_auth_token
    end

    def expect_ended(session)
      get '/api/v1/profile', headers: session
      expect(response).to have_http_status(:unauthorized)
    end

    def expect_theirs_alone(other, session)
      expect_signed_in_to_new(own_account)
      expect(places).to contain_exactly([other.id, 'agent'], [own_account.id, 'administrator'])
      expect(User.from_email(email)).to be_confirmed
      expect(password_opens?(strangers_password)).to be(false)
      expect(password_opens?(password)).to be(true)
      expect_ended(session)
    end

    it 'gets their own account with the password they set, when it was before they asked' do
      other = added_by_a_stranger
      session = held_by_a_stranger

      expect { sign_up_by_email }.to change(Account, :count).by(1).and not_change(User, :count)

      expect_theirs_alone(other, session)
    end

    it 'gets the same when it was between the letter and the button' do
      link = link_for
      other = added_by_a_stranger
      session = held_by_a_stranger

      expect { choose_password(link) }.to change(Account, :count).by(1).and not_change(User, :count)

      expect_theirs_alone(other, session)
      expect(person.name).to eq('Alex Example')
    end

    # The account they are in once the second factor is set up.
    def account_after_a_second_factor(setup)
      post '/auth/sign_in', params: { mfa_setup_token: setup, otp_code: person.reload.current_otp }, as: :json
      get '/api/v1/profile', headers: response.headers.slice('access-token', 'client', 'uid', 'expiry', 'token-type')
      response.parsed_body['account_id']
    end

    def expect_second_factor_first(account)
      expect(person.tokens).to be_blank
      post '/auth/sign_in', params: { email: email, password: password }, as: :json
      expect(response).to have_http_status(:partial_content)
      expect(account_after_a_second_factor(response.parsed_body.fetch('mfa_setup_token'))).to eq(account.id)
    end

    it 'has no session before a second factor is set up, when that account requires one' do
      added_by_a_stranger.update!(enforce_mfa: true)

      expect { sign_up_by_email }.to change(Account, :count).by(1)

      expect_sent_to_sign_in(made: own_account)
      expect_second_factor_first(own_account)
    end

    it 'has none either when their own account of a store requires one' do
      store = store_account
      store.update!(enforce_mfa: true)
      create(:user, email: email, account: store, skip_confirmation: false)

      expect { sign_up_by_email }.not_to change(Account, :count)

      expect_sent_to_sign_in
      expect_second_factor_first(store)
    end
  end

  describe 'a user who confirmed the e-mail and has no account of their own' do
    # An invited colleague with a second factor. They sign in with a password of
    # their own, and are where they were invited to.
    let(:other) { create(:account, name: 'Not theirs') }
    let!(:colleague) do
      create(:user, email: email, name: 'Olena', password: 'TheirPassword1!', account: other, inviter: create(:user),
                    otp_secret: User.generate_otp_secret, otp_required_for_login: true)
    end

    it 'gets a letter with a link whose page asks for neither a name nor a password' do
      link = link_for(website: 'Example.com/shop')

      expect(letters.sole.body.decoded).to start_with('You already use Inclamo Helpdesk with this email.')
      expect { open_link(link) }.not_to(change { made })

      expect(response).to have_http_status(:ok)
      expect_not_kept_by_the_browser
      expect(document.css('main label').map(&:text)).to eq(['Your website', 'Your email'])
      expect(document.css('main input:not([type=hidden])').map { |field| field['value'] }).to eq(['https://example.com', email])
      expect(accepted_by_the_button.text.squish).to eq('By pressing “Create account” you accept the terms and the privacy policy.')
      expect(document.at_css('main button').text).to eq('Create account')
    end

    it 'gets the account by the button, with no session, and nothing of theirs is changed' do
      before = stored(colleague)

      expect { press_the_button(link_for(website: 'Example.com/shop', lang: 'uk')) }
        .to change(Account, :count).by(1).and not_change(User, :count)

      expect_sent_to_sign_in made: own_account, locale: 'uk'
      expect_not_kept_by_the_browser
      expect(stored(colleague)).to eq(before)
      expect(places).to contain_exactly([other.id, 'agent'], [own_account.id, 'administrator'])
      expect(own_account).to have_attributes(name: 'example.com', locale: 'uk', limits: { 'agents' => 5 })
      expect(Inclamo::WebsiteAccount.sole).to have_attributes(user_id: colleague.id, made_via: 'email', terms_version: '2026-12',
                                                              terms_accepted_at: be_present)
    end

    it 'signs in with the password they have and their second factor, and lands in the account made for them' do
      press_the_button(link_for)

      post '/auth/sign_in', params: { email: email, password: 'TheirPassword1!' }, as: :json
      expect(response).to have_http_status(:partial_content)
      post '/auth/sign_in', params: { mfa_token: response.parsed_body.fetch('mfa_token'), otp_code: colleague.reload.current_otp }, as: :json

      expect(response.parsed_body.dig('data', 'account_id')).to eq(own_account.id)
    end

    it 'keeps their name and password when a form sends others' do
      before = stored(colleague)

      choose_password(link_for, 'AnotherPassword1!', name: 'Somebody Else')

      expect_sent_to_sign_in made: own_account
      expect(stored(colleague)).to eq(before)
      expect(Inclamo::WebsiteAccount.count).to eq(1)
    end

    it 'gets one account by two presses and two letters, and the same page after each' do
      links = [link_for, link_for(lang: 'uk')]

      expect { press_the_button(links.first) }.to change(Inclamo::WebsiteAccount, :count).by(1)
      expect_sent_to_sign_in made: own_account
      expect { press_the_button(links.last) }.not_to change(Inclamo::WebsiteAccount, :count)
      expect_sent_to_sign_in locale: 'uk'
      expect { press_the_button(links.first) }.not_to change(Inclamo::WebsiteAccount, :count)
      expect_sent_to_sign_in

      ask_for_letter
      send_letters
      expect(letters.last.subject).to eq('You already have an Inclamo Helpdesk account')
    end

    it 'accepts nothing for terms the page did not show' do
      expect { choose_password(link_for, nil, name: nil, version: '2026-11') }.not_to(change { made })

      expect_shown_again('The terms have changed. Please read them and accept them again.')
    end

    it 'gets none over the day\'s number' do
      travel_to(Time.now.utc.beginning_of_day + 12.hours)
      sign_up_by_email('sam@example.test')
      reset!
      link = link_for

      with_modified_env(INCLAMO_SIGNUP_DAILY_LIMIT: '1') { expect { press_the_button(link) }.not_to(change { made }) }

      expect_sign_up_page('too-many-today')
    ensure
      Redis::Alfred.delete('INCLAMO_OPERATOR_ALARM::website_sign_up_day')
    end

    it 'leaves the browser no session of another user' do
      cookies['cw_d_session_info'] = create(:user, account: create(:account)).create_new_auth_token.to_json

      press_the_button(link_for)

      expect(response.location).to start_with('/app/login?error=account-ready&')
      expect(cookies['cw_d_session_info']).to be_blank
    end
  end

  describe 'the name' do
    it 'is asked for again when it is missing, and is one line of plain text' do
      link = link_for
      [nil, '', " \t\n ", "\u00a0"].each do |name|
        expect { choose_password(link, name: name) }.not_to(change { made })
        expect_shown_again('Please enter your name.')
        expect(document.at_css('#sign_up_name')['aria-invalid']).to eq('true')
      end
      choose_password(link_for(lang: 'uk'), name: '')
      expect_shown_again('Введіть, будь ласка, своє ім’я.')

      choose_password(link, name: "  Olena\n Kovalenko\u0007 ")
      expect(person.name).to eq('Olena Kovalenko')
    end

    it 'stays in its field when something else is wrong, as text and not as a part of the page' do
      choose_password(link_for, 'too-weak', name: '"><img src=x onerror=alert(1)>')

      expect(document.at_css('#sign_up_name')['value']).to eq('"><img src=x onerror=alert(1)>')
      expect(document.css('[onerror]')).to be_empty
    end

    it 'is never an e-mail, and never longer than a user can have' do
      sign_up_by_email
      expect(person.name).to eq('Alex Example')
      reset!
      choose_password(link_for('sam@example.test'), name: ' Sam@Example.test ')
      expect(User.from_email('sam@example.test').name).to eq('Sam')
      reset!
      choose_password(link_for('kim@example.test'), name: 'Кім' * 100)
      expect(User.from_email('kim@example.test').name).to eq('Кім' * 85)
    end
  end

  describe 'a person who has a user by then' do
    it 'is sent to sign in when the store app was quicker: no password is set and nothing is made' do
      link = link_for
      provision(admin: { email: email })
      before = stored(person)

      expect { choose_password(link) }.not_to(change { made })

      expect_sent_to_sign_in
      expect(stored(person)).to eq(before)
      expect(places).to eq([[provisioned.account_id, 'administrator']])
      expect(password_opens?(password)).to be(false)
      open_link(link)
      expect_sent_to_sign_in
    end

    it 'is sent to sign in at a second press and by a used link, and stays signed in where they are' do
      link = link_for
      choose_password(link)
      expect(dashboard_session).to be_present
      session = cookies['cw_d_session_info']

      expect { choose_password(link) && open_link(link) }.not_to(change { made })

      expect_sent_to_sign_in
      expect(cookies['cw_d_session_info']).to eq(session)
    end

    it 'reads the login page in the language they signed up in, also by a used link and in a browser of another' do
      link = link_for(lang: 'uk')
      choose_password(link)
      reset!

      open_link(link)

      expect_sent_to_sign_in locale: 'uk'
    end

    it 'does not get another password by the link of another letter' do
      first = link_for
      second = link_for
      choose_password(first)
      reset!

      expect { choose_password(second, 'AnotherPassword1!') }.not_to(change { made })

      expect_sent_to_sign_in
      expect(password_opens?(password)).to be(true)
      expect(password_opens?('AnotherPassword1!')).to be(false)
    end

    it 'finds nobody else\'s session on the login page' do
      other = create(:user, account: create(:account))
      link = link_for
      create(:user, email: email, account: create(:account))
      cookies['cw_d_session_info'] = other.create_new_auth_token.to_json

      choose_password(link)

      expect(response.location).to eq('/app/login?error=account-ready&locale=en')
      expect(cookies['cw_d_session_info']).to be_blank
    end
  end

  describe 'the day\'s number and the switch' do
    let(:webhook) { 'https://chat.example.test/hook' }

    after { Redis::Alfred.delete('INCLAMO_OPERATOR_ALARM::website_sign_up_day') }

    it 'makes nobody an account over the number, and the link still works after it' do
      # Midday, so the example is within one day.
      travel_to(Time.now.utc.beginning_of_day + 12.hours)
      alarm = stub_request(:post, webhook)
      sign_up_by_email('sam@example.test')
      link = link_for

      with_modified_env(INCLAMO_SIGNUP_DAILY_LIMIT: '1', ALERT_WEBHOOK_URL: webhook) do
        expect { choose_password(link) }.not_to(change { made })
      end
      expect_sign_up_page('too-many-today')
      expect(alarm.with { |request| JSON.parse(request.body)['text'].include?('1 accounts were made today') }).to have_been_requested.once

      expect { choose_password(link) }.to change(Inclamo::WebsiteAccount, :count).by(1)
      expect(dashboard_session).to be_present
    end

    it 'makes nobody an account once the way is closed: its addresses are unknown ones' do
      link = link_for

      [{ INCLAMO_SIGNUP_EMAIL: nil }, { SMTP_ADDRESS: nil }, { INCLAMO_APP_PROVISIONING_SECRET: nil }].each do |closed|
        with_modified_env(closed) do
          open_link(link)
          expect(response).to have_http_status(:not_found)
          expect { choose_password(link) }.not_to(change { made })
          expect(response).to have_http_status(:not_found)
        end
      end

      choose_password(link)
      expect(dashboard_session).to be_present
    end
  end

  describe 'one mailbox' do
    let(:email) { 'na.me@gmail.com' }

    def expect_one_account
      expect(Inclamo::WebsiteAccount.count).to eq(1)
      expect(User.where(email: %w[na.me@gmail.com name@gmail.com name+shop@gmail.com]).count).to eq(1)
    end

    it 'signed up by e-mail and then with Google under another spelling is signed in to the account it has' do
      sign_up_by_email
      account = own_account
      reset!

      expect { sign_up_with_google(email: 'name@gmail.com', page: { website: 'other.example' }) }.not_to(change { made })

      expect_signed_in_to(account)
      expect_one_account
      expect(password_opens?(password)).to be(true)
    end

    it 'signed up with Google and then by e-mail gets the letter of a known person' do
      sign_up_with_google(email: 'name@gmail.com')

      ask_for_letter('name+shop@gmail.com')
      send_letters

      expect(letters('name+shop@gmail.com').sole.subject).to eq('You already have an Inclamo Helpdesk account')
      expect_one_account
    end

    it 'gets one account by two letters that went to two spellings' do
      first = link_for('na.me@gmail.com')
      second = link_for('name+shop@gmail.com')

      choose_password(first)
      reset!
      expect { choose_password(second) }.not_to(change { made })

      expect_sent_to_sign_in
      expect_one_account
      expect(password_opens?(password)).to be(true)
    end

    it 'gets one account under both names Gmail has' do
      sign_up_by_email('al.ex.one@gmail.com')
      account = own_account
      reset!

      ask_for_letter('alexone@googlemail.com')
      send_letters

      expect(letters('alexone@googlemail.com').sole.subject).to eq('You already have an Inclamo Helpdesk account')
      expect(own_account).to eq(account)
    end

    it 'is not asked about for an address Google does not run' do
      sign_up_by_email('info@shop.com')
      reset!
      allow(Inclamo::WebsiteAccount).to receive(:of_mailbox).and_call_original

      expect { sign_up_with_google(email: 'info+shop@shop.com') }.not_to(change { made })

      expect_sign_up_page('other-mailbox')
      expect(Inclamo::WebsiteAccount).not_to have_received(:of_mailbox)
    end

    it 'is asked with Google before a throw-away service, a domain the operator blocked and the day\'s number' do
      sign_up_by_email
      account = own_account
      reset!
      allow_any_instance_of(Account::SignUpEmailValidationService) # rubocop:disable RSpec/AnyInstance
        .to receive(:perform).and_raise(CustomExceptions::Account::InvalidEmail.new({ domain_blocked: true }))

      with_modified_env(INCLAMO_SIGNUP_DAILY_LIMIT: '1') { sign_up_with_google(email: 'name@gmail.com') }

      expect_signed_in_to(account)
    end

    it 'leaves a user under the other spelling as they were: Google signs in the one with the account' do
      sign_up_by_email
      account = own_account
      other = create(:user, email: 'name@gmail.com', account: create(:account), inviter: create(:user), skip_confirmation: false)
      before = stored(other)
      reset!

      expect { sign_up_with_google(email: 'name@gmail.com') }.not_to(change { made })

      expect_signed_in_to(account)
      expect(stored(other)).to eq(before)
    end

    it 'gets a second one once the user left the first' do
      sign_up_by_email
      AccountUser.find_by!(user: person).destroy!
      reset!

      expect { sign_up_with_google(email: 'name@gmail.com') }.to change(Inclamo::WebsiteAccount, :count).by(1)
    end

    it 'does not open the login page to another spelling: Google leads them to the sign-up page as before' do
      sign_up_by_email
      reset!

      sign_in_with_google(email: 'name@gmail.com')

      expect_sign_up_page('no-account', lang: nil)
    end
  end
end
