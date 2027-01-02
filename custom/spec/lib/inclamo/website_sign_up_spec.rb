# frozen_string_literal: true

require 'rails_helper'
require 'rake'

# What website sign-up needs before it is open, and how the operator reads what
# is missing. That the page and its form follow it is in
# custom/spec/requests/inclamo/website_sign_up/page_spec.rb.
RSpec.describe Inclamo::WebsiteSignUp do
  let(:of_google) do
    { INCLAMO_APP_PROVISIONING_SECRET: 'spec-provisioning-secret-0123456789abcdef-0123456789abcdef',
      INCLAMO_GOOGLE_CLIENT_ID: 'client-id-for-specs', INCLAMO_GOOGLE_CLIENT_SECRET: 'client-secret-for-specs' }
  end
  let(:values) do
    { INCLAMO_SIGNUP_GOOGLE: 'true', INCLAMO_SIGNUP_CAPTCHA_SITE_KEY: 'captcha-site-key-for-specs',
      INCLAMO_SIGNUP_CAPTCHA_SECRET: 'captcha-secret-for-specs', INCLAMO_SIGNUP_TERMS_URL: 'https://terms.example.test/website',
      INCLAMO_SIGNUP_TERMS_VERSION: 'version-for-specs', INCLAMO_SIGNUP_PRIVACY_URL: 'https://terms.example.test/privacy' }
  end
  let(:of_email) do
    { INCLAMO_SIGNUP_EMAIL: 'true', SMTP_ADDRESS: 'mail-server.example.test', MAILER_SENDER_EMAIL: 'Example Helpdesk <hello@example.test>' }
  end
  let(:of_ai) { { INCLAMO_SIGNUP_AI_TICKETS: '50', INCLAMO_SIGNUP_AI_VOICE_MINUTES: '30' } }
  let(:names) { values.keys.map(&:to_s) }
  let(:task) do
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    load Rails.root.join('custom/lib/tasks/inclamo_sign_in.rake') unless Rake::Task.task_defined?('inclamo:sign_in:status')
    Rake::Task['inclamo:sign_in:status']
  end

  around do |example|
    enabled = Rack::Attack.enabled
    Rack::Attack.enabled = true
    with_modified_env(of_google.merge(values).merge(of_email.merge(of_ai).transform_values { nil })) { example.run }
  ensure
    Rack::Attack.enabled = enabled
  end

  before do
    allow(Inclamo::Health).to receive(:passes?).with(:backup).and_return(true)
    allow(Inclamo::Health).to receive(:passes?).with(:restore_test).and_return(false)
  end

  # The lines after those of signing in with Google. They name each setting,
  # those in `missing` as the ones that are not there.
  def status_lines(state, by_email, missing, domain, free_ai)
    line = ->(name) { "#{name}: #{missing.include?(name.to_s) ? 'missing' : 'set'}" }
    names.map(&line) + ["Website sign-up with Google is #{state}."] +
      of_email.keys.map(&line) + ["Website sign-up by e-mail is #{by_email}."] +
      ['Health check backup: good', 'Health check restore_test: failing', "MAILER_INBOUND_EMAIL_DOMAIN: #{domain}"] +
      of_ai.keys.map { |name| "#{name}: #{free_ai}" }
  end

  # Runs the command, which never says a value.
  def expect_status(state, by_email: 'closed', missing: of_email.keys.map(&:to_s), domain: 'missing, so answers in the chat are not sent by e-mail',
                    free_ai: 'missing, so the page does not say what the free AI gives')
    lines = status_lines(state, by_email, missing, domain, free_ai)
    task.reenable

    expect { task.invoke }.to output("#{(Inclamo::GoogleSignIn.status + lines).join("\n")}\n").to_stdout
    said = values.merge(of_email, of_ai).except(:INCLAMO_SIGNUP_GOOGLE, :INCLAMO_SIGNUP_EMAIL).values.select { |value| lines.join.include?(value) }
    expect(said).to eq([])
  end

  it 'is open with everything set, and the command says so without a value, with the two health checks' do
    expect(described_class).to be_open
    expect_status('open')
  end

  it 'closes nothing without a domain for the answers in a chat, which the command names' do
    with_modified_env(MAILER_INBOUND_EMAIL_DOMAIN: 'chat.example.test') { expect_status('open', domain: 'set') }
    InstallationConfig.create!(name: 'MAILER_INBOUND_EMAIL_DOMAIN', value: 'chat.example.test')
    GlobalConfig.clear_cache
    expect_status('open', domain: 'set')
  ensure
    GlobalConfig.clear_cache
  end

  it 'is closed by default: nothing of it is set and nothing is logged' do
    allow(Rails.logger).to receive(:warn)

    with_modified_env(names.index_with { nil }) do
      expect(described_class).not_to be_open
      expect(described_class.settings.values + described_class.email_settings.values).to all(be(false))
      described_class.warn_when_it_stays_closed
    end

    expect(Rails.logger).not_to have_received(:warn)
  end

  %w[INCLAMO_SIGNUP_GOOGLE INCLAMO_SIGNUP_CAPTCHA_SITE_KEY INCLAMO_SIGNUP_CAPTCHA_SECRET INCLAMO_SIGNUP_TERMS_URL INCLAMO_SIGNUP_TERMS_VERSION
     INCLAMO_SIGNUP_PRIVACY_URL].each do |name|
    it "is closed without #{name}, and the command names it" do
      [nil, ' '].each do |nothing|
        with_modified_env(name => nothing) do
          expect(described_class).not_to be_open
          expect_status('closed', missing: [name, *of_email.keys.map(&:to_s)])
        end
      end
    end
  end

  it 'is closed while signing in with Google is' do
    of_google.each_key do |name|
      with_modified_env(name => nil) { expect(described_class).not_to be_open }
    end
    Rack::Attack.enabled = false
    expect(described_class).not_to be_open
    expect_status('closed')
  end

  it 'is switched on by one word and nothing like it' do
    ['false', '1', 'yes', 'TRUE', 'true '].each do |word|
      with_modified_env(INCLAMO_SIGNUP_GOOGLE: word) { expect(described_class.open?).to be(word.strip == 'true') }
    end
  end

  describe 'the way by e-mail' do
    around { |example| with_modified_env(of_email) { example.run } }

    def ways
      [described_class.google_open?, described_class.email_open?, described_class.open?]
    end

    it 'is open next to the one with Google, and the command names both' do
      expect(ways).to eq([true, true, true])
      expect_status('open', by_email: 'open', missing: [])
    end

    it 'needs nothing of Google\'s client nor its switch, and neither way opens or closes the other' do
      %i[INCLAMO_GOOGLE_CLIENT_ID INCLAMO_GOOGLE_CLIENT_SECRET INCLAMO_SIGNUP_GOOGLE].each do |name|
        with_modified_env(name => nil) { expect(ways).to eq([false, true, true]) }
      end
      with_modified_env(INCLAMO_SIGNUP_EMAIL: nil) { expect(ways).to eq([true, false, true]) }
      with_modified_env(INCLAMO_SIGNUP_EMAIL: nil, INCLAMO_SIGNUP_GOOGLE: nil) { expect(ways).to eq([false, false, false]) }
    end

    %w[INCLAMO_SIGNUP_EMAIL SMTP_ADDRESS MAILER_SENDER_EMAIL].each do |name|
      it "is closed without #{name}, which the command names, and the one with Google stays open" do
        [nil, ' '].each do |nothing|
          with_modified_env(name => nothing) do
            expect(ways).to eq([true, false, true])
            expect_status('open', by_email: 'closed', missing: [name])
          end
        end
      end
    end

    it 'is closed without what both ways need' do
      (%i[INCLAMO_APP_PROVISIONING_SECRET] + values.keys.without(:INCLAMO_SIGNUP_GOOGLE)).each do |name|
        with_modified_env(name => nil) { expect(ways).to eq([false, false, false]) }
      end
      Rack::Attack.enabled = false
      expect(ways).to eq([false, false, false])
    end

    it 'is switched on by one word, and sends from nothing but an address' do
      ['false', '1', 'yes', 'TRUE'].each { |word| with_modified_env(INCLAMO_SIGNUP_EMAIL: word) { expect(described_class).not_to be_email_open } }
      ['Example Helpdesk', 'hello@', '<<', 'Example <hello>'].each do |sender|
        with_modified_env(MAILER_SENDER_EMAIL: sender) { expect(described_class.email_settings).to include('MAILER_SENDER_EMAIL' => false) }
      end
      with_modified_env(MAILER_SENDER_EMAIL: 'hello@example.test') { expect(described_class).to be_email_open }
    end

    it 'is named in the log when the process starts, by itself, when it was switched on and stays closed' do
      allow(Rails.logger).to receive(:warn)

      described_class.warn_when_it_stays_closed
      with_modified_env(INCLAMO_SIGNUP_EMAIL: nil, SMTP_ADDRESS: nil) { described_class.warn_when_it_stays_closed }
      expect(Rails.logger).not_to have_received(:warn)
      with_modified_env(SMTP_ADDRESS: nil, INCLAMO_SIGNUP_GOOGLE: nil) { described_class.warn_when_it_stays_closed }

      expect(Rails.logger).to have_received(:warn).with('[inclamo sign-up] by e-mail closed, missing: SMTP_ADDRESS').once
    end
  end

  # The line of the page about the free AI, which closes nothing: what it says is
  # in page_spec.rb.
  describe 'what the free AI gives in a month' do
    it 'is the operator\'s two numbers' do
      with_modified_env(of_ai) { expect(described_class.ai_allowance).to eq(tickets: 50, voice_minutes: 30) }
      with_modified_env(of_ai.transform_values { |number| " #{number} " }) do
        expect(described_class.ai_allowance).to eq(tickets: 50, voice_minutes: 30)
      end
    end

    it 'is not known without both, each a whole number above zero, and the page stays open' do
      expect(described_class.ai_allowance).to be_nil
      of_ai.keys.product([nil, '', ' ', '0', '-5', '12.5', '1,000', '50 tickets', 'many']).each do |name, value|
        with_modified_env(of_ai.merge(name => value)) do
          expect(described_class.ai_allowance).to be_nil, "#{name}=#{value.inspect}"
          expect(described_class).to be_open
        end
      end
    end

    it 'is what the command names, each number set or missing, and never says' do
      with_modified_env(of_ai) { expect_status('open', free_ai: 'set') }
      with_modified_env(of_ai.merge(INCLAMO_SIGNUP_AI_VOICE_MINUTES: 'many')) do
        expect(described_class.status).to include('INCLAMO_SIGNUP_AI_TICKETS: set',
                                                  'INCLAMO_SIGNUP_AI_VOICE_MINUTES: missing, so the page does not say what the free AI gives')
      end
    end

    it 'has what is missing of it named in the log when the process starts, when a number was set and the page does not say it' do
      allow(Rails.logger).to receive(:warn)

      described_class.warn_of_half_an_allowance
      with_modified_env(of_ai) { described_class.warn_of_half_an_allowance }
      expect(Rails.logger).not_to have_received(:warn)
      with_modified_env(INCLAMO_SIGNUP_AI_TICKETS: '50') { described_class.warn_of_half_an_allowance }
      with_modified_env(of_ai.transform_values { 'many' }) { described_class.warn_of_half_an_allowance }

      said = '[inclamo sign-up] the page does not say what the free AI gives, missing:'
      expect(Rails.logger).to have_received(:warn).with("#{said} INCLAMO_SIGNUP_AI_VOICE_MINUTES").once
      expect(Rails.logger).to have_received(:warn).with("#{said} INCLAMO_SIGNUP_AI_TICKETS, INCLAMO_SIGNUP_AI_VOICE_MINUTES").once
    end
  end

  it 'takes only addresses people can open for the terms and the privacy policy' do
    ['terms', '/terms', 'javascript:alert(1)', 'https://', 'mailto:terms@example.test', 'https://exa mple.test'].each do |address|
      %w[INCLAMO_SIGNUP_TERMS_URL INCLAMO_SIGNUP_PRIVACY_URL].each do |name|
        with_modified_env(name => address) { expect(described_class.settings).to include(name => false) }
      end
    end
  end

  it 'gives the terms and the privacy policy of a language where the operator named them, else those of all' do
    both = ->(language) { [described_class.terms_url(language), described_class.privacy_url(language)] }
    general = ['https://terms.example.test/website', 'https://terms.example.test/privacy']
    expect([both['uk'], both['en'], both[nil]]).to all(eq(general))

    with_modified_env(INCLAMO_SIGNUP_TERMS_URL_UK: 'https://terms.example.test/uk', INCLAMO_SIGNUP_PRIVACY_URL_UK: 'javascript:alert(1)') do
      expect(both['uk']).to eq(['https://terms.example.test/uk', general.last])
      expect([both['en'], both['fr'], both[nil]]).to all(eq(general))
      # One language's address does not stand for all of them.
      with_modified_env(INCLAMO_SIGNUP_TERMS_URL: nil) do
        expect(described_class.terms_url('uk')).to be_nil
        expect(described_class.settings).to include('INCLAMO_SIGNUP_TERMS_URL' => false)
      end
    end
  end

  describe 'the log when the process starts' do
    before { allow(Rails.logger).to receive(:warn) }

    it 'names all that a switched-on sign-up lacks, those of Google included' do
      with_modified_env(INCLAMO_GOOGLE_CLIENT_ID: nil, INCLAMO_SIGNUP_CAPTCHA_SECRET: nil) { described_class.warn_when_it_stays_closed }

      expect(Rails.logger).to have_received(:warn)
        .with('[inclamo sign-up] closed, missing: INCLAMO_GOOGLE_CLIENT_ID, INCLAMO_SIGNUP_CAPTCHA_SECRET').once
    end

    it 'says nothing when it is open, or not switched on' do
      described_class.warn_when_it_stays_closed
      with_modified_env(INCLAMO_SIGNUP_GOOGLE: 'false', INCLAMO_SIGNUP_CAPTCHA_SECRET: nil) { described_class.warn_when_it_stays_closed }

      expect(Rails.logger).not_to have_received(:warn)
    end
  end

  it 'asks hCaptcha itself, whatever another address is set outside the end-to-end stack' do
    elsewhere = { INCLAMO_SIGNUP_CAPTCHA_SCRIPT_URL: 'http://elsewhere.test/api.js', INCLAMO_SIGNUP_CAPTCHA_VERIFY_URL: 'http://elsewhere.test/verify' }

    with_modified_env(**elsewhere, INCLAMO_E2E: nil) do
      expect([described_class.captcha_script_url, described_class.captcha_verify_url])
        .to eq(['https://js.hcaptcha.com/1/api.js', 'https://api.hcaptcha.com/siteverify'])
    end
    with_modified_env(**elsewhere, INCLAMO_E2E: '1') do
      expect([described_class.captcha_script_url, described_class.captcha_verify_url]).to eq(elsewhere.values)
    end
  end

  describe 'the language of the page' do
    def language(chosen, browser)
      described_class::Language.of(chosen, browser)
    end

    it 'is the one the browser puts first of the two there are, else English' do
      { 'uk-UA,uk;q=0.9,en;q=0.8' => 'uk', 'ru,uk;q=0.8,en;q=0.7' => 'uk', 'en-GB,uk;q=0.9' => 'en', 'en;q=0.5, uk;q=0.8' => 'uk',
        'uk;q=0, de' => 'en', 'de-DE' => 'en', '*' => 'en', ';;,' => 'en', '' => 'en', nil => 'en' }
        .each { |browser, expected| expect(language(nil, browser)).to eq(expected), browser.inspect }
    end

    it 'is the one the person chose on the page' do
      expect([language('en', 'uk'), language('uk', 'en'), language('fr', 'uk'), language(['uk'], 'en')]).to eq(%w[en uk uk en])
    end
  end

  it 'loads every file under the name the autoloader expects' do
    %w[lib app/jobs app/mailers].each do |place|
      expect { Rails.autoloaders.main.eager_load_dir(Rails.root.join("custom/#{place}/inclamo/website_sign_up").to_s) }.not_to raise_error
    end
  end
end
