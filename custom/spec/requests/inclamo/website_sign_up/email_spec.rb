# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/sign_up_by_email_requests')

# Asking for a letter on the sign-up page: what the page offers, what it
# answers, and that nobody can tell from the answer who is known. Which letter
# goes is in custom/spec/jobs/inclamo/website_sign_up/letter_job_spec.rb, and
# what its link opens in confirmation_spec.rb.
RSpec.describe 'Website sign-up: by e-mail', type: :request do
  include_context 'with sign-up by e-mail'

  let(:email) { 'alex@example.test' }

  def field(name)
    document.at_css("[name='sign_up[#{name}]']")
  end

  def buttons
    document.css('main button').map { |button| [button.text, button['formaction']] }
  end

  # Shown again with a line, and no letter on its way.
  def expect_turned_back(line)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(said).to eq(line)
    expect_no_letter
  end

  def expect_no_letter
    expect(enqueued_jobs.pluck(:job)).not_to include(Inclamo::WebsiteSignUp::LetterJob)
    expect(sign_up_keys).to be_empty
  end

  describe 'the page' do
    it 'offers both ways while both are open, in both languages' do
      open_page
      expect(buttons).to eq([['Continue with Google', nil], ['Continue with e-mail', SignUpByEmailRequests::ASK]])
      expect(document.at_css('main form')['action']).to eq(WebsiteSignUpRequests::CONTINUE)
      expect(document.at_css("label[for='sign_up_email']").text).to eq('Your e-mail')
      expect(field('email')['required']).to be_nil

      open_page(lang: 'uk')
      expect(buttons.map(&:first)).to eq(['Продовжити з Google', 'Продовжити з поштою'])
      expect(document.at_css("label[for='sign_up_email']").text).to eq('Ваша пошта')
    end

    it 'offers the e-mail alone without Google\'s client, and an account can be made' do
      with_modified_env(INCLAMO_GOOGLE_CLIENT_ID: nil, INCLAMO_GOOGLE_CLIENT_SECRET: nil) do
        open_page
        expect(buttons.map(&:first)).to eq(['Continue with e-mail'])
        expect(document.at_css('main form')['action']).to eq(SignUpByEmailRequests::ASK)
        expect(field('email')['required']).to eq('required')
        continue_with_google
        expect(response).to have_http_status(:not_found)

        expect { sign_up_by_email }.to change(Inclamo::WebsiteAccount, :count).by(1)
        expect(dashboard_session).to be_present
      end
    end

    it 'offers Google alone without a mail server or a sender, and a request sent straight there is one to an unknown address' do
      [{ SMTP_ADDRESS: nil }, { MAILER_SENDER_EMAIL: '' }, { INCLAMO_SIGNUP_EMAIL: nil }].each do |missing|
        with_modified_env(missing) do
          open_page
          expect(buttons.map(&:first)).to eq(['Continue with Google'])
          expect(field('email')).to be_nil

          expect { ask_for_letter }.not_to(change { made })
          expect(response).to have_http_status(:not_found)
          expect_no_letter
        end
      end
    end

    it 'says to a person whose mailbox Google does not run that they can go on by e-mail, while they can' do
      google = 'Google does not run the mailbox of this address, so we cannot accept it here. Use a Gmail or Google Workspace address. ' \
               'Already a user? Sign in with your password.'
      open_page(notice: 'other-mailbox')
      expect(said).to eq("#{google} You can continue with your e-mail instead.")
      open_page(notice: 'other-mailbox', lang: 'uk')
      expect(said).to end_with('Увійдіть з паролем. Можна продовжити з поштою.')

      with_modified_env(INCLAMO_SIGNUP_EMAIL: nil) { open_page(notice: 'other-mailbox') }
      expect(said).to eq(google)
    end

    it 'is where a person whom Google signs in and nobody knows here is led while the e-mail is the only way' do
      with_modified_env(INCLAMO_SIGNUP_GOOGLE: nil) { expect { sign_in_with_google }.not_to(change { made }) }
      expect_sign_up_page('no-account', lang: nil)

      with_modified_env(INCLAMO_SIGNUP_GOOGLE: nil, INCLAMO_SIGNUP_EMAIL: nil) { sign_in_with_google }
      expect_login_page('google-no-account')
    end

    it 'takes the form for either button with the token of this visit' do
      previous = [ActionController::Base.allow_forgery_protection, ActionController::Base.per_form_csrf_tokens]
      ActionController::Base.allow_forgery_protection = ActionController::Base.per_form_csrf_tokens = true
      open_page
      token = document.at_css("[name='authenticity_token']")['value']

      ask_for_letter
      expect_turned_back('That did not work. Please try again.')
      post SignUpByEmailRequests::ASK, params: { authenticity_token: token, sign_up: { website: 'example.com', terms: '1', terms_version: '2026-12',
                                                                                       email: email }, 'h-captcha-response' => 'answer' }
      expect(said).to eq(SignUpByEmailRequests::CHECK_MAIL)
      post WebsiteSignUpRequests::CONTINUE, params: { authenticity_token: token, sign_up: { website: 'example.com', terms: '1',
                                                                                            terms_version: '2026-12' },
                                                      'h-captcha-response' => 'answer' }
      expect(response.location).to start_with('https://accounts.google.com/')
    ensure
      ActionController::Base.allow_forgery_protection, ActionController::Base.per_form_csrf_tokens = previous
    end
  end

  describe 'its answer' do
    it 'says to look in the mail and keeps what was entered, to ask again; nobody is there yet' do
      expect { ask_for_letter(' Alex@Example.TEST ') && send_letters }.not_to(change { made })

      expect(response).to have_http_status(:ok)
      expect(response.headers['Cache-Control']).to eq('no-store')
      expect(said).to eq(SignUpByEmailRequests::CHECK_MAIL)
      expect(field('email')['value']).to eq(' Alex@Example.TEST ')
      expect(field('website')['value']).to eq('example.com')
      expect(field('terms')['checked']).to eq('checked')
      expect(letters.size).to eq(1)

      ask_for_letter(lang: 'uk')
      expect(said).to eq('Перевірте пошту: ми надіслали листа з посиланням. Воно діє 24 години. Листа немає? ' \
                         'Подивіться у спамі або надішліть запит ще раз.')
    end

    # What a browser is given, but for the secrets that differ from one request
    # to the next anyway.
    def answer(address)
      ask_for_letter(address)
      headers = response.headers.to_h.except('X-Request-Id', 'x-request-id', 'X-Runtime', 'x-runtime', 'Set-Cookie', 'set-cookie', 'ETag', 'etag')
      [response.status, headers, response.body.gsub(/(name="authenticity_token" value=")[^"]+/, '\1').gsub(address, 'the address')]
    end

    it 'is the same to the byte for an e-mail nobody has, one a user has, and one that gets no more letters' do
      unknown = answer(email)
      create(:user, email: 'otto@example.test', account: create(:account), role: :administrator)

      expect(answer('otto@example.test')).to eq(unknown)
      3.times { ask_for_letter }
      send_letters
      expect(letters.size).to eq(3)
      expect(answer(email)).to eq(unknown)
      send_letters
      expect(letters.size).to eq(3)
    end

    it 'does not wait for anybody to be looked up' do
      allow(User).to receive(:from_email).and_call_original
      allow(Inclamo::WebsiteAccount).to receive(:of_mailbox).and_call_original

      ask_for_letter

      expect(User).not_to have_received(:from_email)
      expect(Inclamo::WebsiteAccount).not_to have_received(:of_mailbox)
    end
  end

  describe 'a form that is turned back' do
    it 'has a text that is not one e-mail address' do
      ['alex', '', nil, 'alex@example', 'alex@example.test,sam@example.test', 'a b@example.test', "alex@example.test\nsam@example.test",
       '"alex"@example.test', 'al..ex@gmail.com'].each do |text|
        ask_for_letter(text)
        expect_turned_back('This does not look like an e-mail address. Enter it like name@example.com.')
        expect(field('email')['aria-invalid']).to eq('true')
      end
      ask_for_letter('alex', lang: 'uk')
      expect_turned_back('Це не схоже на адресу пошти. Введіть її так, як name@example.com.')
      expect(a_request(:post, WebsiteSignUpRequests::CAPTCHA_URL)).not_to have_been_made
    end

    it 'has an address of a throw-away service, or of a domain the operator blocked' do
      ask_for_letter('alex@mailinator.com')
      expect_turned_back('Please use a permanent e-mail address.')
      expect(field('email')['value']).to eq('alex@mailinator.com')

      allow(GlobalConfigService).to receive(:load).and_call_original
      allow(GlobalConfigService).to receive(:load).with('BLOCKED_EMAIL_DOMAINS', '').and_return("blocked.example.test\nother.example.test")
      ask_for_letter('alex@blocked.example.test')
      expect_turned_back('Please use a permanent e-mail address.')
    end

    it 'lacks what sign-up with Google asks for as well' do
      ask_for_letter(website: 'my shop')
      expect_turned_back('This does not look like the address of a website. Enter it like example.com.')
      ask_for_letter(terms: nil)
      expect_turned_back('To continue, please accept the terms and the privacy policy.')
      ask_for_letter(version: '2025-01')
      expect_turned_back('The terms have changed. Please read them and accept them again.')
      stub_captcha({ success: false })
      ask_for_letter
      expect_turned_back('That did not work. Please try again.')
    end
  end
end
