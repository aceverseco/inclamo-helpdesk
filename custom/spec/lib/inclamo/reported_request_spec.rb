# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/sentry_reports')

# What a report to Sentry holds of its request. Every secret is made up.
RSpec.describe Inclamo::ReportedRequest do
  include_context 'with reports to Sentry'

  # The body in the report of a request with it.
  def reported(body, type: 'application/json')
    env = Rack::MockRequest.env_for('/api/v1/example', :method => 'POST', :input => body, 'CONTENT_TYPE' => type)
    Sentry.with_scope do |scope|
      scope.set_rack_env(env)
      Sentry.capture_message('example')
    end
    reports.last['request']['data']
  end

  it 'hides what the request log hides, however deep, and keeps the rest' do
    body = { platform: 'prom', credentials: { token: 'key-a' }, admin: { email: 'admin@example.com', role: 'owner' }, list: [{ password: 'pass-a' }] }

    expect(reported(body.to_json)).to eq('platform' => 'prom', 'credentials' => '[FILTERED]', 'list' => [{ 'password' => '[FILTERED]' }],
                                         'admin' => { 'email' => '[FILTERED]', 'role' => 'owner' })
    expect(reported([{ token: 'key-a', name: 'Example' }].to_json)).to eq([{ 'token' => '[FILTERED]', 'name' => 'Example' }])
  end

  it 'hides it in a form too' do
    expect(reported('user[password]=pass-a&user[name]=Example', type: 'application/x-www-form-urlencoded'))
      .to eq('user' => { 'password' => '[FILTERED]', 'name' => 'Example' })
  end

  it 'leaves out a body that cannot be read or was cut short' do
    long = { credentials: { token: 'key-a' }, text: 'x' * Sentry::RequestInterface::MAX_BODY_LIMIT }.to_json

    expect(['token=key-a', '"key-a"', '{"token":"key-a"', long].map { |body| reported(body) }).to all(eq('[FILTERED]'))
  end

  it 'leaves a report without a body or without a request as it is' do
    expect(reported('')).to be_blank
    Sentry.capture_message('example')
    expect(reports.last).to include('message' => 'example')
    expect(reports.last).not_to have_key('request')
  end

  it 'is asked once for a report, however often the code was reloaded' do
    2.times { Rails.application.reloader.prepare! }

    expect(Sentry::Scope.global_event_processors).to eq([described_class::PROCESSOR])
  end
end
