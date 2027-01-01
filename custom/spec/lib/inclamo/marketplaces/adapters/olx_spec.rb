# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/olx_chats')

# OLX's answers in the form of its documentation. Every number, name, token and
# secret is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Olx do
  let(:tokens) { { 'access_token' => 'olx-access-for-specs', 'refresh_token' => 'olx-refresh-for-specs' } }
  let(:connection) { build(:inclamo_marketplace_connection, platform: 'olx', credentials: tokens, options: { 'country' => 'ua' }) }
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:site) { 'https://www.olx.ua' }
  let(:me) { "#{site}/api/partner/users/me" }
  let(:threads) { "#{site}/api/partner/threads" }
  let(:token_call) { "#{site}/api/open/oauth/token" }
  let(:person) { { id: 4501, name: 'Example Seller', email: 'seller@example.com', phone: '+15005550101', is_business: false } }
  let(:granted) do
    { access_token: 'olx-access-new', expires_in: 900, token_type: 'bearer', scope: 'v2 read write', refresh_token: 'olx-refresh-new' }
  end
  let(:block) { '<html><head><title>ERROR: The request could not be satisfied</title></head></html>' }
  let(:application) { { OLX_UA_CLIENT_ID: '200001', OLX_UA_CLIENT_SECRET: 'olx-secret-for-specs' } }

  around do |example|
    with_modified_env(FRONTEND_URL: 'https://helpdesk.example.com/', INCLAMO_E2E: nil, **application) { example.run }
  end

  before { OlxChats.forget_calls }

  def answer(body, status: 200, headers: {})
    { status: status, body: body.is_a?(String) ? body : body.to_json, headers: headers }
  end

  def stub_account(user: { data: person }, chats: { data: [{ id: 1, uuid: 'chat-1' }] })
    stub_request(:get, me).to_return(user.is_a?(Hash) && user.key?(:status) ? user : answer(user))
    stub_request(:get, threads).with(query: { limit: '1' }).to_return(chats.is_a?(Hash) && chats.key?(:status) ? chats : answer(chats))
  end

  def stub_tokens(given = answer(granted))
    stub_request(:post, token_call).to_return(given)
  end

  def refused(code, status:)
    answer({ error: code, error_description: 'in the words of OLX' }, status: status)
  end

  def platform_answers(how)
    given = { wrong_key: refused('invalid_token', status: 401), no_right: refused('insufficient_scope', status: 401),
              throttled: answer('', status: 429, headers: { 'Retry-After' => '30' }), broken: answer('<html></html>', status: 500),
              nonsense: answer('<html>Sign in</html>') }
    return stub_account if how == :dialogs
    return stub_request(:get, me).to_timeout if how == :silent

    stub_account(user: given.fetch(how))
  end

  def adapter(purpose: :check)
    Inclamo::Marketplaces.adapter(connection, purpose: purpose)
  end

  # The error a call raises, with all that could be read out of it.
  def failure
    OlxChats.forget_calls
    yield
    nil
  rescue errors => e
    expect("#{e.message} #{e.inspect} #{e.cause.inspect}").not_to match(/olx-access|olx-refresh|olx-secret|olx-code|in the words of OLX/)
    e
  end

  it_behaves_like 'a marketplace adapter'

  it 'renews nothing ahead of time and reads the chats once a minute' do
    expect(described_class).to have_attributes(renew_ahead: 0, oauth?: true, credential_fields: [], requests_per_minute: 540)
    expect(described_class.feeds(connection).map(&:to_h)).to eq([{ key: 'threads', seconds: 60, optional: false, public: false, right: nil }])
  end

  describe 'the application of a country' do
    def countries(**env)
      with_modified_env(OLX_UA_CLIENT_ID: nil, OLX_UA_CLIENT_SECRET: nil, **env) do
        [described_class.countries.map(&:to_h), described_class.configured?]
      end
    end

    it 'makes the country one to sign in for' do
      expect(countries(**application)).to eq([[{ code: 'ua', title: 'OLX.ua' }], true])
    end

    it 'counts only with both its settings' do
      none = [[], false]

      expect(countries).to eq(none)
      expect(countries(OLX_UA_CLIENT_ID: '200001')).to eq(none)
      expect(countries(OLX_UA_CLIENT_SECRET: 'olx-secret-for-specs')).to eq(none)
      expect(countries(OLX_UA_CLIENT_ID: '200001', OLX_UA_CLIENT_SECRET: ' ')).to eq(none)
    end

    it 'of a country this version does not know changes nothing' do
      expect(countries(OLX_PL_CLIENT_ID: '1', OLX_PL_CLIENT_SECRET: 'x')).to eq([[], false])
      expect(described_class.application('pl')).to be_nil
      expect([nil, ''].map { |country| described_class.application(country) }).to all(be_nil)
    end

    it 'has a time zone that exists' do
      expect(described_class::COUNTRIES.values.map { |country| Time.find_zone(country[:time_zone]) }).to all(be_present)
    end

    it 'is missed as the operator\'s fault, without a request' do
      with_modified_env(OLX_UA_CLIENT_SECRET: nil) do
        [-> { adapter.exchange('olx-code') }, -> { adapter.renew }, -> { adapter.authorize_url('s') }].each do |call|
          expect(failure(&call)).to be_an_instance_of(errors::Forbidden).and(have_attributes(problem: :application_refused))
        end
      end
      connection.options = { 'country' => 'pl' }
      expect(failure { adapter.check }).to be_an_instance_of(errors::Forbidden).and(have_attributes(problem: :application_refused))
      expect(a_request(:any, /olx/)).not_to have_been_made
    end
  end

  describe '#authorize_url' do
    def asked(url)
      uri = URI.parse(url)
      [url.split('?').first, Rack::Utils.parse_query(uri.query)]
    end

    it "is OLX's sign-in page with the application, the state and the address to come back to" do
      expect(asked(adapter.authorize_url('1.2.nonce.signature')))
        .to eq(["#{site}/oauth/authorize/",
                { 'client_id' => '200001', 'response_type' => 'code', 'scope' => 'read write v2', 'state' => '1.2.nonce.signature',
                  'redirect_uri' => 'https://helpdesk.example.com/inclamo/olx/callback' }])
      expect(adapter.authorize_url('s')).not_to include('olx-secret')
    end

    it 'is on the stand-in in the end-to-end environment only, as every other call' do
      with_modified_env(INCLAMO_MARKETPLACE_OLX_URL: 'http://stand-in.test/olx') do
        expect(adapter.authorize_url('s')).to start_with("#{site}/oauth/authorize/?")
        with_modified_env(INCLAMO_E2E: '1') do
          stub_request(:get, 'http://stand-in.test/olx/api/partner/users/me').to_return(answer(person))
          stub_request(:get, 'http://stand-in.test/olx/api/partner/threads?limit=1').to_return(answer([]))

          expect(adapter.authorize_url('s')).to start_with('http://stand-in.test/olx/oauth/authorize/?')
          expect(adapter.check.external_account_id).to eq('ua:4501')
        end
      end
    end
  end

  describe '#exchange' do
    before { freeze_time }

    it 'gives the code and the application in a JSON body, and keeps the tokens with their ends' do
      call = stub_tokens.with(
        body: { grant_type: 'authorization_code', code: 'olx-code', scope: 'read write v2', client_id: '200001',
                client_secret: 'olx-secret-for-specs', redirect_uri: 'https://helpdesk.example.com/inclamo/olx/callback' },
        headers: { 'Content-Type' => 'application/json', 'Version' => '2.0' }
      )

      got = adapter.exchange('olx-code')

      expect(call).to have_been_requested.once
      expect(got).to have_attributes(credentials: { 'access_token' => 'olx-access-new', 'refresh_token' => 'olx-refresh-new' },
                                     expires_at: 900.seconds.from_now, renewal_expires_at: 30.days.from_now)
      expect("#{got.inspect} #{got} #{adapter.inspect}").not_to match(/olx-access|olx-refresh|olx-secret/)
    end

    it 'leaves the end open when OLX does not tell it' do
      [granted.except(:expires_in), granted.merge(expires_in: nil), granted.merge(expires_in: 'soon'), granted.merge(expires_in: 0)].each do |given|
        stub_tokens(answer(given))

        expect(adapter.exchange('olx-code').expires_at).to be_nil
      end
      stub_tokens(answer(granted.merge(expires_in: '60')))
      expect(adapter.exchange('olx-code').expires_at).to eq(60.seconds.from_now)
    end

    it 'does not take an access narrower than reading and writing' do
      ['v2 read', 'v2 write', 'v2', %w[v2 read]].each do |scope|
        stub_tokens(answer(granted.merge(scope: scope)))

        expect(failure { adapter.exchange('olx-code') }).to be_an_instance_of(errors::Forbidden), scope.inspect
      end
      ['write read', %w[read write], nil].each do |scope|
        stub_tokens(answer(granted.merge(scope: scope)))

        expect(failure { adapter.exchange('olx-code') }).to be_nil, scope.inspect
      end
    end

    it 'does not take an answer without usable tokens' do
      ['[]', '"ok"', '<html></html>', granted.except(:access_token), granted.except(:refresh_token), granted.merge(access_token: "a\nb"),
       granted.merge(access_token: 5)].each do |given|
        stub_tokens(answer(given))

        expect(failure { adapter.exchange('olx-code') }).to be_an_instance_of(errors::InvalidResponse), given.inspect
      end
    end
  end

  describe '#renew' do
    before { freeze_time }

    it 'asks with the refresh token and brings the new pair' do
      call = stub_tokens.with(body: { grant_type: 'refresh_token', refresh_token: 'olx-refresh-for-specs', client_id: '200001',
                                      client_secret: 'olx-secret-for-specs' }, headers: { 'Version' => '2.0' })

      expect(adapter.renew).to have_attributes(credentials: { 'access_token' => 'olx-access-new', 'refresh_token' => 'olx-refresh-new' },
                                               expires_at: 900.seconds.from_now, renewal_expires_at: 30.days.from_now)
      expect(call).to have_been_requested.once
    end

    it 'moves the end of the right to renew only with a new refresh token' do
      connection.renewal_expires_at = 12.days.from_now
      [granted.merge(refresh_token: 'olx-refresh-for-specs'), granted.except(:refresh_token)].each do |given|
        stub_tokens(answer(given))

        expect(adapter.renew).to have_attributes(renewal_expires_at: 12.days.from_now,
                                                 credentials: include('refresh_token' => 'olx-refresh-for-specs'))
      end
    end

    it 'brings a narrower access all the same: its refresh token is the one that works' do
      stub_tokens(answer(granted.merge(scope: 'v2 read')))

      expect(adapter.renew.credentials).to include('refresh_token' => 'olx-refresh-new')
    end

    it 'does not ask without a refresh token' do
      connection.credentials = { 'access_token' => 'olx-access-for-specs' }

      expect(failure { adapter.renew }).to be_an_instance_of(errors::Unauthorized)
      expect(a_request(:any, /olx/)).not_to have_been_made
    end
  end

  describe '#check' do
    it 'reads the account and one chat, each with the version and without the type of a body' do
      stub_account

      expect(adapter.check).to have_attributes(external_account_id: 'ua:4501', name: 'Example Seller', expires_at: nil)
      [[me, {}], [threads, { limit: '1' }]].each do |url, query|
        expect(a_request(:get, url).with(query: query, headers: { 'Authorization' => 'Bearer olx-access-for-specs', 'Version' => '2.0' }) do |one|
          one.headers.keys.none? { |name| name.casecmp?('content-type') }
        end).to have_been_made.once
      end
    end

    it 'takes answers with and without the wrapper, and an account without chats' do
      [[person, []], [{ data: person }, { data: [] }], [person, { data: [] }]].each do |user, chats|
        stub_account(user: user, chats: chats)

        expect(adapter.check.external_account_id).to eq('ua:4501')
      end
    end

    it 'tells the number where the account has no name, and nothing of the email and the phone' do
      [nil, '', "  \n"].each do |name|
        stub_account(user: person.merge(name: name))

        expect(adapter.check.to_h).to eq(external_account_id: 'ua:4501', name: '4501', expires_at: nil, dialogs: [])
      end
    end

    it 'does not take an answer without an account or without a list of chats' do
      [[person.except(:id), []], [person.merge(id: 'a b'), []], [[], []], [person, { data: nil }], [person, { data: {} }], [person, {}]]
        .each do |user, chats|
          stub_account(user: user, chats: chats)

          expect(failure { adapter.check }).to be_an_instance_of(errors::InvalidResponse), [user, chats].inspect
        end
    end

    it 'sees an application that was approved without chats' do
      stub_account(chats: answer({ error: { status: 403, title: 'Forbidden' } }, status: 403))

      expect(failure { adapter.check }).to be_an_instance_of(errors::Forbidden).and(have_attributes(problem: :right_missing))
    end

    it 'does not ask without a token a header can carry' do
      [nil, { 'access_token' => "a\nX-Other: 1" }, { 'refresh_token' => 'olx-refresh-for-specs' }].each do |credentials|
        connection.credentials = credentials

        expect(failure { adapter.check }).to be_an_instance_of(errors::Unauthorized)
      end
      expect(a_request(:any, /olx/)).not_to have_been_made
    end
  end

  # Only what is said against the seller's own access may end in asking the
  # seller to sign in again: Unauthorized.
  describe 'whose fault a refusal is' do
    include_context 'with no marketplace calls counted'

    # An address OLX has shut out is not asked again for a while: each answer
    # here is one to the first question.
    def refusal(&)
      forget_marketplace_calls
      failure(&)
    end

    def from_token(given)
      stub_tokens(given)
      %i[renew exchange].map { |call| refusal { call == :renew ? adapter.renew : adapter.exchange('olx-code') } }
    end

    def from_api(given)
      stub_account(user: given)
      refusal { adapter.check }
    end

    it "is the seller's: a dead refresh token or code, whatever its status, and a token OLX does not take" do
      [400, 401].each { |status| expect(from_token(refused('invalid_grant', status: status))).to all(be_an_instance_of(errors::Unauthorized)) }
      expect(from_api(refused('invalid_token', status: 401))).to be_an_instance_of(errors::Unauthorized)
      expect(from_api(answer('', status: 401))).to be_an_instance_of(errors::Unauthorized)
    end

    it "is the operator's: an application switched off, with another secret or without a right we ask for, whoever says so" do
      application_refused = be_an_instance_of(errors::Forbidden).and(have_attributes(problem: :application_refused))

      [refused('invalid_client', status: 401), refused('invalid_client', status: 400), refused('unauthorized_client', status: 400),
       refused('invalid_scope', status: 400), answer('', status: 401), answer('<html></html>', status: 401),
       answer({ error: { status: 401 } }, status: 401)].each do |given|
        expect(from_token(given)).to all(application_refused), given.inspect
      end
      expect(from_api(refused('invalid_client', status: 401))).to application_refused
    end

    it 'is a right that is missing: a narrower token, or a 403 in JSON' do
      [refused('insufficient_scope', status: 401), answer({ error: { status: 403 } }, status: 403), refused('insufficient_scope', status: 403)]
        .each do |given|
          expect(from_api(given)).to be_an_instance_of(errors::Forbidden).and(have_attributes(problem: :right_missing)), given.inspect
        end
    end

    it "is nobody's: the page of a block, for half an hour unless OLX names a time" do
      blocked = be_an_instance_of(errors::EgressBlocked)

      expect(from_api(answer(block, status: 403))).to blocked.and(have_attributes(retry_after: 1800, outcome_unknown?: false))
      expect(from_token(answer(block, status: 403))).to all(blocked)
      expect(from_api(answer(block, status: 403, headers: { 'Retry-After' => '60' })).retry_after).to eq(60)
    end

    it 'is not decided by OLX being in trouble, whatever the body says' do
      expect(from_token(refused('invalid_grant', status: 503))).to all(be_an_instance_of(errors::Unavailable))
      expect(from_token(answer('', status: 429))).to all(be_an_instance_of(errors::Throttled))
      expect(from_token(answer({ error: 'invalid_request' }, status: 400))).to all(be_an_instance_of(errors::Refused))
      stub_request(:post, token_call).to_timeout
      expect(failure { adapter.renew }).to be_an_instance_of(errors::Timeout)
    end
  end
end
