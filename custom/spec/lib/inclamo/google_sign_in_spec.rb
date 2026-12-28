# frozen_string_literal: true

require 'rails_helper'
require 'rake'

# What sign-in with Google needs before it is open, and how the operator reads
# what is missing. That the page and both addresses follow it is in
# custom/spec/requests/inclamo/google_sign_in/access_spec.rb.
RSpec.describe Inclamo::GoogleSignIn do
  let(:values) do
    { INCLAMO_APP_PROVISIONING_SECRET: 'spec-provisioning-secret-0123456789abcdef-0123456789abcdef',
      INCLAMO_GOOGLE_CLIENT_ID: 'client-id-for-specs', INCLAMO_GOOGLE_CLIENT_SECRET: 'client-secret-for-specs' }
  end
  let(:task) do
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    load Rails.root.join('custom/lib/tasks/inclamo_sign_in.rake') unless Rake::Task.task_defined?('inclamo:sign_in:status')
    Rake::Task['inclamo:sign_in:status']
  end

  around do |example|
    enabled = Rack::Attack.enabled
    Rack::Attack.enabled = true
    with_modified_env(values) { example.run }
  ensure
    Rack::Attack.enabled = enabled
  end

  def run
    task.reenable
    task.invoke
  end

  # Runs the command and checks that no value is in what it prints. After these
  # lines come those of signing up on the website
  # (custom/spec/lib/inclamo/website_sign_up_spec.rb).
  def expect_status(*lines)
    expect { run }.to output("#{(lines + Inclamo::WebsiteSignUp.status).join("\n")}\n").to_stdout
    values.each_value { |value| expect(lines.join).not_to include(value) }
  end

  it 'is open with the hosted mark, both values of the client and request limits, and the command says so without a value' do
    expect(described_class).to be_open
    expect_status('INCLAMO_APP_PROVISIONING_SECRET: set', 'INCLAMO_GOOGLE_CLIENT_ID: set', 'INCLAMO_GOOGLE_CLIENT_SECRET: set',
                  'ENABLE_RACK_ATTACK: set', 'Sign-in with Google is open.')
  end

  { 'the hosted mark' => 'INCLAMO_APP_PROVISIONING_SECRET', 'the client\'s id' => 'INCLAMO_GOOGLE_CLIENT_ID',
    'the client\'s secret' => 'INCLAMO_GOOGLE_CLIENT_SECRET' }.each do |what, name|
    it "is closed without #{what}, and the command names #{name}" do
      [nil, ' '].each do |nothing|
        with_modified_env(name => nothing) do
          expect(described_class).not_to be_open
          others = (values.keys.map(&:to_s) + ['ENABLE_RACK_ATTACK']).index_with { |one| one == name ? 'missing' : 'set' }
          expect_status(*others.map { |one, state| "#{one}: #{state}" }, 'Sign-in with Google is closed.')
        end
      end
    end
  end

  it 'is closed while request limits are off, and the command names their switch' do
    Rack::Attack.enabled = false

    expect(described_class).not_to be_open
    expect_status('INCLAMO_APP_PROVISIONING_SECRET: set', 'INCLAMO_GOOGLE_CLIENT_ID: set', 'INCLAMO_GOOGLE_CLIENT_SECRET: set',
                  'ENABLE_RACK_ATTACK: missing', 'Sign-in with Google is closed.')
  end

  describe 'the log when the process starts' do
    before { allow(Rails.logger).to receive(:warn) }

    it 'names the value a half-set client lacks, and not the one it has' do
      with_modified_env(INCLAMO_GOOGLE_CLIENT_SECRET: nil) { described_class.warn_of_half_a_client }
      with_modified_env(INCLAMO_GOOGLE_CLIENT_ID: nil) { described_class.warn_of_half_a_client }

      expect(Rails.logger).to have_received(:warn).with('[inclamo google sign-in] closed: INCLAMO_GOOGLE_CLIENT_SECRET is missing').ordered
      expect(Rails.logger).to have_received(:warn).with('[inclamo google sign-in] closed: INCLAMO_GOOGLE_CLIENT_ID is missing').ordered
    end

    it 'says nothing of a client that is whole, or not there at all' do
      described_class.warn_of_half_a_client
      with_modified_env(INCLAMO_GOOGLE_CLIENT_ID: nil, INCLAMO_GOOGLE_CLIENT_SECRET: nil) { described_class.warn_of_half_a_client }

      expect(Rails.logger).not_to have_received(:warn)
    end
  end

  it 'asks Google itself, whatever another address is set outside the end-to-end stack' do
    attempt = Inclamo::GoogleSignIn::Attempt::Issued.new(state: 'a-state', nonce: 'a-nonce')
    elsewhere = { INCLAMO_GOOGLE_AUTHORIZE_URL: 'http://elsewhere.test/auth', INCLAMO_GOOGLE_TOKEN_URL: 'http://elsewhere.test/token' }

    with_modified_env(**elsewhere, INCLAMO_E2E: nil) do
      expect(described_class.authorize_url(attempt)).to start_with('https://accounts.google.com/o/oauth2/v2/auth?')
      expect(described_class.token_url).to eq('https://oauth2.googleapis.com/token')
    end
    with_modified_env(**elsewhere, INCLAMO_E2E: '1') do
      expect(described_class.authorize_url(attempt)).to start_with('http://elsewhere.test/auth?')
      expect(described_class.token_url).to eq('http://elsewhere.test/token')
    end
  end

  it 'loads every file under the name the autoloader expects' do
    expect { Rails.autoloaders.main.eager_load_dir(Rails.root.join('custom/lib/inclamo/google_sign_in').to_s) }.not_to raise_error
  end
end
