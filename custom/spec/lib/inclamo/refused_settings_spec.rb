# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require Rails.root.join('custom/spec/support/website_sign_up_requests')

# What the operator is told when hCaptcha or Google refuses what is set for
# them: once a day in their chat, and in rake inclamo:sign_in:status until the
# service takes it again. The person who was turned back sees "try again".
RSpec.describe Inclamo::RefusedSettings, type: :request do
  include_context 'with website sign-up'

  let(:webhook) { 'https://chat.example.test/hook' }
  # What reached the operator's chat.
  let(:alarms) { [] }
  let(:task) do
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    load Rails.root.join('custom/lib/tasks/inclamo_sign_in.rake') unless Rake::Task.task_defined?('inclamo:sign_in:status')
    Rake::Task['inclamo:sign_in:status']
  end

  around { |example| with_modified_env(ALERT_WEBHOOK_URL: webhook) { example.run } }

  before do
    stub_request(:post, webhook).to_return do |request|
      alarms << JSON.parse(request.body)['text']
      { status: 200 }
    end
  end

  after do
    %w[captcha google].each do |service|
      ["INCLAMO_REFUSED_SETTINGS::#{service}", "INCLAMO_OPERATOR_ALARM::refused_settings_#{service}"].each { |key| Redis::Alfred.delete(key) }
    end
  end

  # What the status command prints after what is set and what is missing.
  def status
    task.reenable
    before = $stdout
    $stdout = screen = StringIO.new
    task.invoke
    screen.string.lines(chomp: true) - Inclamo::GoogleSignIn.status - Inclamo::WebsiteSignUp.status
  ensure
    $stdout = before
  end

  def keys_refused(code = 'invalid-input-secret')
    stub_captcha({ success: false, 'error-codes': [code] })
    continue_with_google
    expect(response).to have_http_status(:unprocessable_entity)
  end

  def google_refuses(code, status: 401)
    stub_google(status: status, body: { error: code, error_description: 'Unauthorized' }.to_json)
    sign_in_with_google_as_it_is
    expect(response.location).to eq('/app/login?error=google-failed')
  end

  # As sign_in_with_google, with the answer that is stubbed by now.
  def sign_in_with_google_as_it_is
    press_button
    come_back
  end

  it 'says nothing while nothing was refused' do
    expect(status).to be_empty
  end

  it 'is told of captcha keys hCaptcha does not take, once a day, and shows it with its time until it takes them' do
    freeze_time do
      3.times { keys_refused }

      advice = "hCaptcha does not take the captcha's keys (invalid-input-secret), so nobody can sign up. Compare INCLAMO_SIGNUP_CAPTCHA_SITE_KEY " \
               'and INCLAMO_SIGNUP_CAPTCHA_SECRET with the site key and the secret in hCaptcha.'
      expect(alarms).to eq(["Helpdesk helpdesk.example.test: #{advice}"])
      expect(status).to eq(["Refused at #{Time.current.utc.iso8601}, and not accepted since: #{advice}"])
    end
    travel_to(1.day.from_now + 1.minute) { keys_refused('sitekey-secret-mismatch') }
    expect(status.sole).to include('(sitekey-secret-mismatch)')

    stub_captcha
    continue_with_google
    expect(status).to be_empty
  end

  it 'is told of a client Google does not take, and what its redirect address has to be' do
    freeze_time
    %w[invalid_client unauthorized_client deleted_client redirect_uri_mismatch].each do |code|
      google_refuses(code, status: 400)
      expect(status).to eq(["Refused at #{Time.current.utc.iso8601}, and not accepted since: Google does not take the client (#{code}), " \
                            'so nobody comes in with Google. Compare INCLAMO_GOOGLE_CLIENT_ID and INCLAMO_GOOGLE_CLIENT_SECRET with the client ' \
                            'in Google, which has to name https://helpdesk.example.test/inclamo/google/callback among its redirect addresses.'])
    end
    expect(alarms).to contain_exactly(a_string_including('helpdesk.example.test', '(invalid_client)'))

    sign_up_with_google
    expect(status).to be_empty
  end

  it 'is told nothing of an attempt that was refused for itself, which clears nothing either' do
    keys_refused
    google_refuses('invalid_client')
    kept = status
    alarms.clear

    [{ success: false, 'error-codes': ['invalid-input-response'] }, 'not json'].each do |answer|
      stub_captcha(answer)
      continue_with_google
    end
    stub_captcha
    [[400, { error: 'invalid_grant' }.to_json], [503, 'invalid_client'], [400, '["invalid_client"]'], [200, '{}'], [200, 'not json']]
      .each do |status, body|
        stub_google(status: status, body: body)
        sign_in_with_google_as_it_is
      end
    get '/inclamo/google/callback', params: { error: 'redirect_uri_mismatch', state: 'x' }

    expect(alarms).to be_empty
    expect(status).to eq(kept)
  end

  it 'names no value of a setting and nothing of the person' do
    log = logged { keys_refused && google_refuses('invalid_client') }

    values = [WebsiteSignUpRequests::SETTINGS.values_at(:INCLAMO_SIGNUP_CAPTCHA_SITE_KEY, :INCLAMO_SIGNUP_CAPTCHA_SECRET),
              GoogleSignInRequests::CLIENT_SECRET, GoogleSignInRequests::EMAIL].flatten
    [log, *alarms, *status].each { |text| values.each { |value| expect(text).not_to include(value) } }
    expect(log).to include('[inclamo alarm] refused_settings_captcha: ', '[inclamo alarm] refused_settings_google: ')
  end
end
