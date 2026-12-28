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
  let(:names) { values.keys.map(&:to_s) }
  let(:task) do
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    load Rails.root.join('custom/lib/tasks/inclamo_sign_in.rake') unless Rake::Task.task_defined?('inclamo:sign_in:status')
    Rake::Task['inclamo:sign_in:status']
  end

  around do |example|
    enabled = Rack::Attack.enabled
    Rack::Attack.enabled = true
    with_modified_env(of_google.merge(values)) { example.run }
  ensure
    Rack::Attack.enabled = enabled
  end

  before do
    allow(Inclamo::Health).to receive(:passes?).with(:backup).and_return(true)
    allow(Inclamo::Health).to receive(:passes?).with(:restore_test).and_return(false)
  end

  # Runs the command: after the lines of signing in with Google it names each
  # setting, `missing` as the one that is not there, and never a value.
  def expect_status(state, missing: nil)
    lines = names.map { |name| "#{name}: #{name == missing ? 'missing' : 'set'}" } +
            ["Website sign-up with Google is #{state}.", 'Health check backup: good', 'Health check restore_test: failing']
    task.reenable

    expect { task.invoke }.to output("#{(Inclamo::GoogleSignIn.status + lines).join("\n")}\n").to_stdout
    values.except(:INCLAMO_SIGNUP_GOOGLE).each_value { |value| expect(lines.join).not_to include(value) }
  end

  it 'is open with everything set, and the command says so without a value, with the two health checks' do
    expect(described_class).to be_open
    expect_status('open')
  end

  it 'is closed by default: nothing of it is set and nothing is logged' do
    allow(Rails.logger).to receive(:warn)

    with_modified_env(names.index_with { nil }) do
      expect(described_class).not_to be_open
      expect(described_class.settings.values).to all(be(false))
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
          expect_status('closed', missing: name)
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

  it 'takes only addresses people can open for the terms and the privacy policy' do
    ['terms', '/terms', 'javascript:alert(1)', 'https://', 'mailto:terms@example.test', 'https://exa mple.test'].each do |address|
      %w[INCLAMO_SIGNUP_TERMS_URL INCLAMO_SIGNUP_PRIVACY_URL].each do |name|
        with_modified_env(name => address) { expect(described_class.settings).to include(name => false) }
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
    expect { Rails.autoloaders.main.eager_load_dir(Rails.root.join('custom/lib/inclamo/website_sign_up').to_s) }.not_to raise_error
  end
end
