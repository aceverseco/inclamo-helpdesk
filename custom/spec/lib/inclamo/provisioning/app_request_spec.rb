# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/website_account_notices')

# A signed request of the helpdesk to the store app, whatever it is about: how
# it is signed and sent, and what is read of the answer.
RSpec.describe Inclamo::Provisioning::AppRequest do
  include_context 'with the app told of website accounts'

  let(:url) { account_url(42) }
  let(:body) { '{"contract":2}' }

  def ask(method: :put, url: self.url, **)
    described_class.new(method: method, url: url, body: body, request_id: SecureRandom.uuid, **).call
  end

  def not_answered(reason)
    raise_error(described_class::NotAnswered, reason)
  end

  it 'reproduces the worked example of the contract' do
    example = WebsiteAccountNoticeStubs::EXAMPLE
    parts = example.slice(:timestamp, :request_id, :path, :body)
    expect(Inclamo::Provisioning::Signature.sign(example[:secret], method: 'PUT', **parts)).to eq(example[:signature])

    with_modified_env INCLAMO_APP_PROVISIONING_SECRET: example[:secret] do
      stub = stub_request(:put, 'https://app.example.com/helpdesk/accounts/42')
             .with(body: example[:body], headers: { 'Content-Type' => 'application/json', 'X-Inclamo-Timestamp' => '1800007260',
                                                    'X-Inclamo-Request-Id' => example[:request_id], 'X-Inclamo-Signature' => example[:signature] })

      described_class.new(method: :put, url: 'https://app.example.com/helpdesk/accounts/42', body: example[:body],
                          request_id: example[:request_id], timestamp: example[:timestamp]).call

      expect(stub).to have_been_requested.once
    end
  end

  it 'signs the path as sent, the app\'s prefix included, the method and the time of sending' do
    stub_request(:any, /app\.example\.test/)
    travel_to(Time.utc(2026, 12, 29, 10)) { ask(method: :post, url: 'https://app.example.test/some/prefix/accounts/7') }

    expect(a_request(:post, 'https://app.example.test/some/prefix/accounts/7').with do |request|
      headers = request.headers
      headers['X-Inclamo-Timestamp'] == Time.utc(2026, 12, 29, 10).to_i.to_s && headers['X-Inclamo-Signature'] ==
        Inclamo::Provisioning::Signature.sign(ProvisioningRequests::SECRET, timestamp: headers['X-Inclamo-Timestamp'], method: 'POST',
                                                                            request_id: headers['X-Inclamo-Request-Id'],
                                                                            path: '/some/prefix/accounts/7', body: body)
    end).to have_been_made.once
  end

  it 'signs with the current secret, also while the previous one is still accepted' do
    stub_request(:put, url)
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET_PREVIOUS: 'previous-secret-0123456789abcdef-0123456789') { ask }

    expect(a_request(:put, url).with do |request|
      Inclamo::Provisioning::Signature.match?([ProvisioningRequests::SECRET], request.headers['X-Inclamo-Signature'],
                                              timestamp: request.headers['X-Inclamo-Timestamp'], method: 'PUT', body: body,
                                              request_id: request.headers['X-Inclamo-Request-Id'], path: '/helpdesk/accounts/42')
    end).to have_been_made.once
  end

  it 'takes a PUT through the outbound filter, which refuses a private address' do
    stub = stub_request(:put, url).to_return(status: 200, body: '{}')
    allow(SsrfFilter).to receive(:put).and_call_original

    expect(ask.status).to eq(200)
    expect(SsrfFilter).to have_received(:put).once
    expect(stub).to have_been_requested.once

    private_address = ->(_host) { [IPAddr.new('10.0.0.7')] }
    expect { ask(resolver: private_address) }.to not_answered('SsrfFilter::PrivateIPAddress')
    expect(stub).to have_been_requested.once
  end

  it 'calls the address directly where private networks are allowed, as a test stack does' do
    stub = stub_request(:put, 'http://stand-in-app:8091/helpdesk/accounts/42').with(body: body, headers: { 'X-Inclamo-Signature' => /\Asha256=\h{64}\z/ })
                                                                              .to_return(status: 201, body: '{"account_id":42}')
    allow(SafeFetch).to receive(:allow_private_network?).and_return(true)

    expect(ask(url: 'http://stand-in-app:8091/helpdesk/accounts/42')).to have_attributes(status: 201, fields: { 'account_id' => 42 })
    expect(stub).to have_been_requested.once
  end

  it 'answers a redirect as it is, and does not follow it' do
    stub_request(:put, url).to_return(status: 307, headers: { 'Location' => 'https://elsewhere.example.test/accounts/42' })

    expect(ask).to have_attributes(status: 307, fields: {}, code: nil)
    expect(a_request(:any, /elsewhere/)).not_to have_been_made
  end

  it 'waits ten seconds for the whole answer unless told otherwise, and says by its class what went wrong' do
    allow(Timeout).to receive(:timeout).and_call_original
    stub_request(:put, url).to_return({ status: 200 }, { status: 200 })
    ask
    ask(time_limit: 3)
    expect(Timeout).to have_received(:timeout).with(10).once
    expect(Timeout).to have_received(:timeout).with(3).once

    stub_request(:put, url).to_timeout
    expect { ask }.to not_answered('Net::OpenTimeout')
    stub_request(:put, url).to_raise(Errno::ECONNREFUSED)
    expect { ask }.to not_answered('Errno::ECONNREFUSED')
  end

  it 'sends nothing without a secret' do
    stub = stub_request(:put, url)
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) { expect { ask }.to raise_error(described_class::NotAnswered) }
    expect(stub).not_to have_been_requested
  end

  it 'reads the fields, the code and the time to wait, and none that do not read' do
    {
      { status: 503, body: '{"error":"unavailable"}', headers: { 'Retry-After' => '60' } } => [{ 'error' => 'unavailable' }, 'unavailable', 60],
      { status: 429, body: '{"error":"Not a code!"}', headers: { 'Retry-After' => 'Wed, 30 Dec 2026 10:00:00 GMT' } } => [{ 'error' => 'Not a code!' }, nil, nil],
      { status: 403, body: "{\"error\":\"\xFF\"}" } => [{ 'error' => "\xFF" }, nil, nil],
      { status: 503, body: '{"error":7}', headers: { 'Retry-After' => '-5' } } => [{ 'error' => 7 }, nil, nil],
      { status: 200, body: '<html>a page</html>' } => [{}, nil, nil],
      { status: 200, body: '[1]' } => [{}, nil, nil],
      { status: 200, body: "{\"a\":\"\xFF\xFE" } => [{}, nil, nil],
      { status: 200, body: { long: 'a' * 65_536 }.to_json } => [{}, nil, nil],
      { status: 204 } => [{}, nil, nil]
    }.each do |answer, (fields, code, wait)|
      stub_request(:put, url).to_return(answer)
      expect(ask).to have_attributes(status: answer[:status], fields: fields, code: code, retry_after: wait)
    end
  end
end
