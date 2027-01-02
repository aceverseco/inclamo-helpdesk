# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/website_sign_up_requests')

# The page on which a person makes an account without a Shopify store, what its
# form asks before anybody is sent to Google, and what keeps it closed. What
# follows Google's answer is in account_spec.rb.
RSpec.describe 'Website sign-up: the page', type: :request do
  include_context 'with website sign-up'

  def links
    document.css('a, link, script, img, iframe, form').filter_map { |element| element['href'] || element['src'] || element['action'] }
  end

  def field(name)
    document.at_css("[name='sign_up[#{name}]']")
  end

  # Shown again with a line, nothing started and nobody sent on.
  def expect_shown_again(line, status: :unprocessable_entity)
    expect(response).to have_http_status(status)
    expect(said).to eq(line)
    expect(response.location).to be_nil
    expect(attempt_keys).to be_empty
    expect(Array(response.headers['Set-Cookie']).join).not_to include('inclamo_google')
  end

  describe 'its first showing' do
    it 'is in English, with the operator\'s terms, and asks for the website, the tick and the captcha' do
      open_page

      expect(response).to have_http_status(:ok)
      expect(response.headers['Cache-Control']).to eq('no-store')
      expect(document.at_css('html')['lang']).to eq('en')
      expect(document.at_css('title').text).to eq('Create your Inclamo Helpdesk account')
      expect(document.at_css('h1').text).to eq('Create your Inclamo Helpdesk account')
      expect(document.at_css('main').text.squish)
        .to include('Free for up to 5 people. No card needed.', 'Your website', 'I have no website', 'I accept the terms and the privacy policy',
                    'Continue with Google', 'Have a Shopify store? Install the Inclamo app, and the account is made there.')
      expect(document.css("label[for='sign_up_terms'] a").map { |link| [link.text, link['href']] })
        .to eq([['the terms', 'https://terms.example.test/website'], ['the privacy policy', 'https://terms.example.test/privacy']])
      expect(field('terms')['checked']).to be_nil
      expect(field('no_website')['checked']).to be_nil
      expect(field('website').to_h.slice('required', 'disabled')).to eq('required' => 'required')
      expect(document.at_css('.h-captcha')['data-sitekey']).to eq('captcha-site-key-for-specs')
      expect(said).to be_nil
    end

    it 'is in Ukrainian for a browser that prefers it, and in the language the person chooses' do
      open_page(browser: 'uk-UA,uk;q=0.9,en;q=0.8')
      expect(document.at_css('html')['lang']).to eq('uk')
      expect(document.at_css('main').text.squish)
        .to include('Створіть акаунт Inclamo Helpdesk', 'Безкоштовно для команди до 5 людей. Картка не потрібна.', 'Ваш сайт', 'У мене немає сайту',
                    'Приймаю умови використання та політику конфіденційності', 'Продовжити через Google',
                    'Маєте магазин на Shopify? Встановіть застосунок Inclamo, і акаунт створиться там.')
      expect(document.at_css('nav a').then { |link| [link.text, link['href']] }).to eq(['English', '/inclamo/sign-up?lang=en'])

      open_page(browser: 'uk', lang: 'en')
      expect(document.at_css('html')['lang']).to eq('en')
      expect(document.at_css('nav a').then { |link| [link.text, link['href']] }).to eq(['Українська', '/inclamo/sign-up?lang=uk'])
    end

    it 'leads to the terms and the privacy policy in its language where the operator has them' do
      ukrainian = ['https://terms.example.test/uk/website', 'https://terms.example.test/uk/privacy']

      with_modified_env(INCLAMO_SIGNUP_TERMS_URL_UK: ukrainian.first, INCLAMO_SIGNUP_PRIVACY_URL_UK: ukrainian.last) do
        open_page(lang: 'uk')
        expect(links).to include(*ukrainian)
        open_page(lang: 'en')
        expect(links).to include('https://terms.example.test/website', 'https://terms.example.test/privacy')
        expect(links).not_to include(*ukrainian)
      end
    end

    describe 'what it says of the free AI' do
      let(:free) { { 'en' => 'Free for up to 5 people. No card needed.', 'uk' => 'Безкоштовно для команди до 5 людей. Картка не потрібна.' } }
      let(:elsewhere) do
        { 'en' => 'Have a Shopify store? Install the Inclamo app, and the account is made there.',
          'uk' => 'Маєте магазин на Shopify? Встановіть застосунок Inclamo, і акаунт створиться там.' }
      end

      # The page's lines beside its form, with these two settings.
      def lines(tickets, minutes, language)
        with_modified_env(INCLAMO_SIGNUP_AI_TICKETS: tickets, INCLAMO_SIGNUP_AI_VOICE_MINUTES: minutes) { open_page(lang: language) }
        expect(response).to have_http_status(:ok)
        document.css('main p').map { |line| line.text.squish }
      end

      it 'is the operator\'s two numbers, right under what is free' do
        { %w[50 30] => 'Every month: up to 50 conversations answered by AI and up to 30 minutes of AI voice in the chat on your website.',
          %w[1 1] => 'Every month: up to 1 conversation answered by AI and up to 1 minute of AI voice in the chat on your website.',
          %w[21 101] => 'Every month: up to 21 conversations answered by AI and up to 101 minutes of AI voice in the chat on your website.' }
          .each { |numbers, line| expect(lines(*numbers, 'en')).to eq([free['en'], line, elsewhere['en']]) }
      end

      it 'has the words of each number in Ukrainian' do
        { %w[50 30] => 'Щомісяця: до 50 розмов, у яких відповідає ШІ, та до 30 хвилин голосу ШІ в чаті на вашому сайті.',
          %w[1 1] => 'Щомісяця: до 1 розмови, у якій відповідає ШІ, та до 1 хвилини голосу ШІ в чаті на вашому сайті.',
          %w[2 4] => 'Щомісяця: до 2 розмов, у яких відповідає ШІ, та до 4 хвилин голосу ШІ в чаті на вашому сайті.',
          %w[5 11] => 'Щомісяця: до 5 розмов, у яких відповідає ШІ, та до 11 хвилин голосу ШІ в чаті на вашому сайті.',
          %w[12 14] => 'Щомісяця: до 12 розмов, у яких відповідає ШІ, та до 14 хвилин голосу ШІ в чаті на вашому сайті.',
          %w[21 22] => 'Щомісяця: до 21 розмови, у якій відповідає ШІ, та до 22 хвилин голосу ШІ в чаті на вашому сайті.',
          %w[111 101] => 'Щомісяця: до 111 розмов, у яких відповідає ШІ, та до 101 хвилини голосу ШІ в чаті на вашому сайті.',
          %w[1000 124] => 'Щомісяця: до 1000 розмов, у яких відповідає ШІ, та до 124 хвилин голосу ШІ в чаті на вашому сайті.' }
          .each { |numbers, line| expect(lines(*numbers, 'uk')).to eq([free['uk'], line, elsewhere['uk']]) }
      end

      it 'is nothing without both, each a whole number above zero' do
        [[nil, nil], ['50', nil], [nil, '30'], ['50', ' '], %w[0 30], %w[50 -1], %w[50 7.5], %w[many 30]].each do |numbers|
          free.each_key { |language| expect(lines(*numbers, language)).to eq([free[language], elsewhere[language]]) }
        end
      end
    end

    it 'leads nowhere of Chatwoot\'s and loads nothing from outside but the captcha' do
      open_page

      expect(response.body).not_to match(/chatwoot/i)
      outside = links.grep(%r{\Ahttps?://})
      expect(outside).to contain_exactly('https://terms.example.test/website', 'https://terms.example.test/privacy',
                                         'https://js.hcaptcha.com/1/api.js?hl=en')
      expect(response.body).not_to include('captcha-secret-for-specs', GoogleSignInRequests::CLIENT_SECRET)
    end

    it 'says why a person is back, in both languages, and nothing for a name it does not know' do
      { 'no-account' => :no_account, 'other-mailbox' => :other_mailbox, 'throw-away' => :throw_away, 'too-many-today' => :too_many_today,
        'old-link' => :link_too_old, 'failed' => :try_again }.each do |name, text|
        open_page(notice: name)
        expect(said).to eq(I18n.t("inclamo.website_sign_up.notices.#{text}", locale: :en))
        open_page(notice: name, lang: 'uk')
        expect(said).to eq(I18n.t("inclamo.website_sign_up.notices.#{text}", locale: :uk))
      end

      open_page(notice: 'something-else')
      expect(said).to be_nil
      get "#{WebsiteSignUpRequests::PAGE}?notice[]=failed"
      expect(said).to be_nil
    end
  end

  describe 'its form' do
    it 'goes on to Google with an attempt of this browser\'s that carries what the person gave' do
      expect { continue_with_google(website: ' Example.com/shop?a=1 ', lang: 'uk') }.not_to(change { made })

      expect(response).to have_http_status(:found)
      expect(response.location).to start_with('https://accounts.google.com/o/oauth2/v2/auth?')
      expect(asked).to include('client_id' => GoogleSignInRequests::CLIENT_ID, 'scope' => 'openid email profile',
                               'redirect_uri' => "#{ProvisioningRequests::HELPDESK_URL}/inclamo/google/callback")
      record = JSON.parse(Redis::Alfred.get(attempt_keys.sole))
      expect(record).to include('purpose' => 'sign_up')
      expect(record['carried']).to include('website' => 'https://example.com', 'language' => 'uk', 'terms_version' => '2026-12')
      expect(Time.zone.parse(record.dig('carried', 'terms_accepted_at'))).to be_within(1.minute).of(Time.current)
      expect(a_request(:post, WebsiteSignUpRequests::CAPTCHA_URL)).to have_been_made.once
    end

    it 'sends nobody on for a text that is not a website\'s address, and keeps it' do
      ['my shop', '', 'alex@example.com', 'localhost', 'ftp://example.com'].each do |text|
        continue_with_google(website: text)
        expect_shown_again('This does not look like the address of a website. Enter it like example.com.')
        expect(field('website')['value']).to eq(text)
        expect(field('website')['aria-invalid']).to eq('true')
        expect(field('terms')['checked']).to eq('checked')
      end
      expect(a_request(:post, WebsiteSignUpRequests::CAPTCHA_URL)).not_to have_been_made
    end

    it 'takes a website in any alphabet, with a path, and shows it back as it was written' do
      continue_with_google(website: 'https://Магазин.укр/каталог', terms: nil)
      expect(field('website')['value']).to eq('https://Магазин.укр/каталог')

      continue_with_google(website: 'https://Магазин.укр/каталог')
      expect(response).to have_http_status(:found)
      expect(JSON.parse(Redis::Alfred.get(attempt_keys.sole))['carried']).to include('website' => 'https://xn--80aairftm.xn--j1amh')
    end

    it 'sends on a person who ticks that they have no website, and takes none from them' do
      ['', 'example.com', 'my shop', nil].each do |text|
        continue_with_google(website: text, no_website: '1')
        expect(response).to have_http_status(:found)
      end

      expect(attempt_keys.map { |key| JSON.parse(Redis::Alfred.get(key)).dig('carried', 'website') }).to eq([nil] * 4)
    end

    it 'keeps that tick when it comes back with a line, and does not ask for the website then' do
      continue_with_google(website: nil, no_website: '1', terms: nil)

      expect_shown_again('To continue, please accept the terms and the privacy policy.')
      expect(field('no_website')['checked']).to eq('checked')
      expect(field('website')['disabled']).to eq('disabled')
    end

    it 'asks for a website without that tick, whatever else its field holds' do
      ['0', 'on', ''].each do |tick|
        continue_with_google(website: '', no_website: tick)
        expect_shown_again('This does not look like the address of a website. Enter it like example.com.')
        expect(field('no_website')['checked']).to be_nil
      end
    end

    it 'takes a page on a service many people share, and this helpdesk, as no website' do
      ['https://www.instagram.com/candles.lviv/', 'facebook.com/candles', ProvisioningRequests::HELPDESK_URL].each do |text|
        continue_with_google(website: text)
        expect(response).to have_http_status(:found)
      end

      expect(attempt_keys.map { |key| JSON.parse(Redis::Alfred.get(key)).dig('carried', 'website') }).to eq([nil] * 3)
    end

    it 'turns back a host that is longer than an account can be made for here, and not at the end of the way' do
      continue_with_google(website: "#{'a.' * 122}shop")

      expect_shown_again('This does not look like the address of a website. Enter it like example.com.')
      expect(attempt_keys).to be_empty
    end

    it 'sends nobody on without the tick, and keeps the website' do
      [nil, '0', 'on', ''].each do |tick|
        continue_with_google(terms: tick, lang: 'uk')
        expect_shown_again('Щоб продовжити, прийміть, будь ласка, умови використання та політику конфіденційності.')
        expect(field('website')['value']).to eq('example.com')
        expect(document.at_css('html')['lang']).to eq('uk')
      end
    end

    it 'accepts nothing for an older version of the terms, and shows the current one without the tick' do
      open_page
      older = field('terms_version')['value']

      with_modified_env(INCLAMO_SIGNUP_TERMS_VERSION: '2027-01', INCLAMO_SIGNUP_TERMS_URL: 'https://terms.example.test/newer') do
        [older, nil, ''].each do |version|
          continue_with_google(version: version)
          expect_shown_again('The terms have changed. Please read them and accept them again.')
          expect(field('terms')['checked']).to be_nil
          expect(field('terms_version')['value']).to eq('2027-01')
          expect(field('website')['value']).to eq('example.com')
          expect(links).to include('https://terms.example.test/newer')
        end
      end
    end

    it 'sends nobody on whom the captcha does not confirm, and asks to try again' do
      stub_captcha({ success: false, 'error-codes': ['invalid-or-already-seen-response'] })
      continue_with_google
      expect_shown_again('That did not work. Please try again.')

      stub_captcha
      continue_with_google(captcha: nil)
      expect_shown_again('That did not work. Please try again.')

      stub_request(:post, WebsiteSignUpRequests::CAPTCHA_URL).to_timeout
      continue_with_google
      expect_shown_again('That did not work. Please try again.')
      expect(field('website')['value']).to eq('example.com')
      expect(field('terms')['checked']).to eq('checked')
    end

    it 'is not taken without the token of this visit\'s page, such as from another site' do
      previous = ActionController::Base.allow_forgery_protection
      ActionController::Base.allow_forgery_protection = true

      continue_with_google

      expect_shown_again('That did not work. Please try again.')
      expect(a_request(:post, WebsiteSignUpRequests::CAPTCHA_URL)).not_to have_been_made
    ensure
      ActionController::Base.allow_forgery_protection = previous
    end

    it 'takes nothing from fields that are not what the page sends' do
      [{ sign_up: 'website' }, { sign_up: { website: ['example.com'], terms: ['1'], terms_version: ['2026-12'] } }, {}].each do |params|
        post WebsiteSignUpRequests::CONTINUE, params: params
        expect(response).to have_http_status(:unprocessable_entity)
      end
      expect(attempt_keys).to be_empty
    end
  end

  describe 'while it is closed' do
    def expect_unknown_addresses
      open_page
      expect(response).to have_http_status(:not_found)
      continue_with_google
      expect(response).to have_http_status(:not_found)
      expect(attempt_keys).to be_empty
      expect(a_request(:post, WebsiteSignUpRequests::CAPTCHA_URL)).not_to have_been_made
    end

    (WebsiteSignUpRequests::SETTINGS.keys + %i[INCLAMO_APP_PROVISIONING_SECRET INCLAMO_GOOGLE_CLIENT_ID INCLAMO_GOOGLE_CLIENT_SECRET]).each do |name|
      it "is an unknown address without #{name}" do
        with_modified_env(name => nil) { expect_unknown_addresses }
      end
    end

    it 'is an unknown address while request limits are off' do
      Rack::Attack.enabled = false

      expect_unknown_addresses
    end

    it 'leaves signing in with Google as it is' do
      with_modified_env(INCLAMO_SIGNUP_GOOGLE: nil) do
        press_button
        expect(response.location).to start_with('https://accounts.google.com/')
      end
    end
  end

  it 'has no address for what an attempt over the limit is answered with' do
    get '/inclamo/sign-up/too_many_attempts'

    expect(response).to have_http_status(:not_found)
  end
end
