# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/sentry_reports')

# What a report to Sentry holds of its request. Every secret is made up.
RSpec.describe Inclamo::ReportedRequest do
  include_context 'with reports to Sentry'

  # The body in the report of a request with it.
  def reported(body, type: 'application/json')
    report_of(Rack::MockRequest.env_for('/api/v1/example', :method => 'POST', :input => body, 'CONTENT_TYPE' => type))['data']
  end

  def report_of(env)
    Sentry.with_scope do |scope|
      scope.set_rack_env(env)
      Sentry.capture_message('example')
    end
    reports.last['request']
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

  it 'hides it in the query of the address, in that of the page before and in the cookies' do
    query = 'code=code-a&state=state-a&user%5Bpassword%5D=pass-a&page=2'
    request = report_of(Rack::MockRequest.env_for("/example?#{query}", 'HTTP_REFERER' => "https://example.com/before?#{query}",
                                                                       'HTTP_COOKIE' => 'inclamo_marketplaces_sign_in=cookie-a; theme=dark'))
    hidden = 'code=[FILTERED]&page=2&state=[FILTERED]&user[password]=[FILTERED]'

    expect(CGI.unescape(request['query_string'])).to eq(hidden)
    expect(CGI.unescape(request['headers']['Referer'])).to eq("https://example.com/before?#{hidden}")
    expect(request['cookies']).to eq('inclamo_marketplaces_sign_in' => '[FILTERED]', 'theme' => 'dark')
    expect(request['url']).to end_with('/example')
  end

  it 'keeps an address without secrets as it is, and leaves out a query that cannot be read' do
    request = report_of(Rack::MockRequest.env_for('/example', 'HTTP_REFERER' => 'https://example.com/before'))
    expect(request).to include('headers' => include('Referer' => 'https://example.com/before'))
    expect(request['query_string']).to be_blank

    ['a=1&a[b]=code-a', 'code=%E0&state[=x'].each do |query|
      expect(report_of(Rack::MockRequest.env_for('/example').merge('QUERY_STRING' => query))['query_string']).not_to match(/code-a|%E0/)
    end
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
