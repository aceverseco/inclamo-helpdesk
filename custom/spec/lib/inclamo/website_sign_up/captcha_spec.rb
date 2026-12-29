# frozen_string_literal: true

require 'rails_helper'

# The check against robots: only hCaptcha's clear yes lets an attempt on, and
# its request holds our secret.
RSpec.describe Inclamo::WebsiteSignUp::Captcha do
  let(:address) { 'https://api.hcaptcha.com/siteverify' }

  around do |example|
    with_modified_env(INCLAMO_SIGNUP_CAPTCHA_SITE_KEY: 'site-key-for-specs', INCLAMO_SIGNUP_CAPTCHA_SECRET: 'secret-for-specs') { example.run }
  end

  # What the operator is told of it is in custom/spec/lib/inclamo/refused_settings_spec.rb.
  before { allow(Inclamo::RefusedSettings).to receive(:refused) }

  def answered(body, status: 200)
    stub_request(:post, address).to_return(status: status, body: body.is_a?(String) ? body : body.to_json)
    described_class.outcome('answer-for-specs')
  end

  it 'passes an answer hCaptcha confirms, asked with our keys and without the visitor\'s network address' do
    asked = stub_request(:post, address)
            .with(body: { secret: 'secret-for-specs', response: 'answer-for-specs', sitekey: 'site-key-for-specs' })
            .to_return(status: 200, body: { success: true, hostname: 'helpdesk.example.test' }.to_json)

    expect(described_class.outcome('answer-for-specs')).to eq(:passed)
    expect(asked).to have_been_requested.once
  end

  it 'refuses one hCaptcha does not confirm, and tells a fault in our keys from it' do
    expect(answered({ success: false, 'error-codes': ['invalid-or-already-seen-response'] })).to eq(:captcha_refused)
    expect(answered({ success: false })).to eq(:captcha_refused)
    %w[missing-input-secret invalid-input-secret sitekey-secret-mismatch].each do |code|
      expect(answered({ success: false, 'error-codes': [code] })).to eq(:captcha_keys_wrong)
      expect(Inclamo::RefusedSettings).to have_received(:refused).with(:captcha, code).once
    end
  end

  it 'refuses an answer that only looks like a yes, or does not read' do
    [{ success: 'true' }, { success: 1 }, { success: nil }, {}].each { |body| expect(answered(body)).to eq(:captcha_refused) }
    ['', 'true', '[]', '[{"success":true}]', 'not json', '<html></html>'].each { |body| expect(answered(body)).to eq(:captcha_unreadable) }
    [500, 302, 401].each { |status| expect(answered({ success: true }, status: status)).to eq(:captcha_unreachable) }
  end

  it 'asks nobody about a missing answer' do
    [nil, '', ' ', ['answer'], { 'a' => 'b' }].each { |answer| expect(described_class.outcome(answer)).to eq(:captcha_missing) }

    expect(a_request(:any, /.*/)).not_to have_been_made
  end

  it 'refuses when there is no answer within five seconds' do
    [Net::ReadTimeout, Errno::ECONNREFUSED, SocketError, OpenSSL::SSL::SSLError].each do |failure|
      stub_request(:post, address).to_raise(failure)
      expect(described_class.outcome('answer-for-specs')).to eq(:captcha_unreachable)
    end

    # The whole call has one limit, whatever each of its steps took.
    allow(Timeout).to receive(:timeout).and_call_original
    allow(Timeout).to receive(:timeout).with(5).and_raise(Timeout::Error)
    expect(described_class.outcome('answer-for-specs')).to eq(:captcha_unreachable)
  end

  it 'goes past instrumentation prepended to Net::HTTP, which would record the secret' do
    seen = []
    recorder = Module.new do
      define_method(:request) do |request, body = nil, &block|
        seen << request.path
        super(request, body, &block)
      end
    end
    allow(Net::HTTP).to receive(:new).and_wrap_original do |original, *arguments|
      original.call(*arguments).tap { |http| http.singleton_class.prepend(recorder) }
    end

    expect(answered({ success: true })).to eq(:passed)
    expect(seen).to be_empty
  end
end
