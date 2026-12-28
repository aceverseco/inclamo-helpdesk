# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')
require Rails.root.join('custom/spec/support/ai_service_stubs')

# Connecting an account that signs in at its platform, shown on a platform of
# the specs' own. Every code, token, number and name is made up.
RSpec.describe Inclamo::Marketplaces::SignIn do
  include AiServiceStubs
  include_context 'with the test marketplace'

  let(:account) { create(:account) }
  let!(:administrators) { create_list(:user, 2, account: account, role: :administrator) }
  let(:errors) { Inclamo::Marketplaces::Error }

  before do
    freeze_time
    test_market.signs_in = true
    test_market.shops = { 'access-a' => '101', 'access-a2' => '101', 'access-b' => '102' }
    test_market.grants = { 'code-a' => test_tokens('access-a', 'refresh-a'), 'code-a2' => test_tokens('access-a2', 'refresh-a2'),
                           'code-b' => test_tokens('access-b', 'refresh-b') }
  end

  def finish(code = 'code-a', **changes)
    described_class.finish(account: account, platform: 'test', country: 'ua', code: code, **changes)
  end

  def connected(**changes)
    create(:inclamo_marketplace_connection, :signed_in, :with_inbox, :with_feeds,
           account: account, platform: 'test', external_account_id: '101', started_at: 3.days.ago, connected_at: 3.days.ago, **changes)
  end

  def made
    [Inclamo::MarketplaceConnection, Inclamo::MarketplaceFeed, Inbox, Channel::Api, InboxMember].map(&:count)
  end

  def row(record)
    Inclamo::MarketplaceConnection.find(record.id)
  end

  describe '.start' do
    def start(**changes)
      described_class.start(account: account, user: administrators.first, platform: 'test', **changes)
    end

    def refusal(**changes)
      start(**changes)
      nil
    rescue Inclamo::Marketplaces::Refusal => e
      e.code
    end

    # What the state in the address was given for.
    def started_for(started)
      state = Rack::Utils.parse_query(URI.parse(started.authorize_url).query)['state']
      Inclamo::Marketplaces::AuthorizationState.take(state, started.browser_token, platform: 'test')
    end

    it "gives the platform's page of the country, with a state for this account and person" do
      started = start(country: 'ua')

      expect(started.authorize_url).to start_with('https://ua.test-market.example/sign-in?state=')
      expect(started_for(started)).to have_attributes(outcome: :valid, account_id: account.id, user_id: administrators.first.id, country: 'ua',
                                                      connection_id: nil)
      expect("#{started.inspect} #{started}").not_to match(/state=|#{started.browser_token}/)
      expect(test_market.calls).to be_empty
    end

    it 'takes the only country there is, and asks which one of several' do
      expect(started_for(start).country).to eq('ua')
      expect(started_for(start(country: ' UA ')).country).to eq('ua')

      test_market.sites = { 'ua' => 'Test Market UA', 'pl' => 'Test Market PL' }
      expect(refusal).to eq(:country_not_offered)
      expect(started_for(start(country: 'pl')).country).to eq('pl')
    end

    it 'refuses a country without an application, a platform that is not offered or has a key, and an installation without encryption' do
      expect([refusal(country: 'pl'), refusal(country: { 'ua' => 1 })]).to all(eq(:country_not_offered))
      expect([refusal(platform: 'prom'), refusal(platform: 'no-such-market'), refusal(platform: '')]).to all(eq(:platform_not_offered))
      with_modified_env(INCLAMO_MARKETPLACES: 'prom') { expect(refusal).to eq(:platform_not_offered) }
      allow(Chatwoot).to receive(:encryption_configured?).and_return(false)
      expect(refusal).to eq(:encryption_missing)
    end

    it 'signs a connection in again in its own country, also on a platform that is not offered any more' do
      test_market.sites = { 'ua' => 'Test Market UA', 'pl' => 'Test Market PL' }
      connection = connected(options: { 'country' => 'pl' })

      with_modified_env(INCLAMO_MARKETPLACES: 'prom') do
        started = start(country: 'ua', connection: connection)

        expect(started.authorize_url).to start_with('https://pl.test-market.example/')
        expect(started_for(started)).to have_attributes(country: 'pl', connection_id: connection.id)
      end
      test_market.sites = { 'ua' => 'Test Market UA' }
      expect(refusal(connection: connection)).to eq(:country_not_offered)
    end
  end

  describe 'an account nobody has connected' do
    it 'gets a connection with its access, and an inbox of the team named after it' do
      record = connect_ai_agent(account, [create(:inbox, account: account)])
      told = Inclamo::Marketplaces::Values::Identity.new(external_account_id: '101', name: " Example\u0000 Seller ", expires_at: nil)
      allow_any_instance_of(test_market).to receive(:check).and_return(told) # rubocop:disable RSpec/AnyInstance

      expect(finish).to eq(:connected)

      connection = Inclamo::MarketplaceConnection.find_by!(account: account)
      expect(connection).to have_attributes(
        platform: 'test', name: 'Example Seller', status: 'connected', external_account_id: '101', options: { 'country' => 'ua' },
        credentials: { 'access_token' => 'access-a', 'refresh_token' => 'refresh-a' }, credential_expires_at: 15.minutes.from_now,
        renewal_expires_at: 30.days.from_now, started_at: 2.minutes.ago, connected_at: Time.current, last_success_at: Time.current
      )
      expect(connection.feeds.pluck(:key, :next_poll_at)).to contain_exactly(['orders', Time.current], ['reviews', Time.current])
      inbox = connection.inbox
      expect(inbox).to have_attributes(name: 'Test Market · Example Seller', channel_type: 'Channel::Api', agent_bot_inbox: nil)
      expect(inbox.members).to match_array(administrators)
      expect(record.reload.covers?(inbox.id)).to be(false)
      expect(test_market.calls).to eq([[:exchange, 'ua', 'code-a']])
    end

    it 'is known by its number, because its tokens change' do
      finish

      digest = Inclamo::MarketplaceConnection.last.credential_digest
      expect(digest).to eq(Inclamo::Marketplaces.account_digest('test', '101')).and match(/\A\h{64}\z/)
      expect(digest).not_to eq(Inclamo::Marketplaces.account_digest('test', '102'))
      Inclamo::MarketplaceConnection.last.update!(credentials: { 'access_token' => 'access-a2', 'refresh_token' => 'refresh-a2' })
      expect(Inclamo::MarketplaceConnection.last.credential_digest).to eq(digest)
    end

    it 'is named by its number when the platform tells no name' do
      finish

      expect(Inclamo::MarketplaceConnection.last).to have_attributes(name: '101', inbox: have_attributes(name: 'Test Market · 101'))
    end

    it 'is asked before anything is saved' do
      open_before = ActiveRecord::Base.connection.open_transactions
      before = made
      seen = nil
      allow(test_market).to receive(:shops).and_wrap_original do |shops|
        seen = [ActiveRecord::Base.connection.open_transactions, made]
        shops.call
      end

      finish

      expect(seen).to eq([open_before, before])
      expect(test_market.calls).to eq([[:exchange, 'ua', 'code-a'], [:check, :check, 'access-a']])
    end
  end

  describe 'an account that was connected here before' do
    it 'comes back to its inbox after a disconnection, and reading starts anew' do
      connection = connected(name: 'Example Seller')
      connection.feeds.update_all(cursor: 'page-7', baseline_at: 2.days.ago)
      connection.disconnect!
      before = made

      expect(finish).to eq(:reconnected)

      expect(made).to eq(before)
      expect(row(connection)).to have_attributes(
        status: 'connected', inbox_id: connection.inbox_id, name: 'Example Seller', disconnected_at: nil, options: { 'country' => 'ua' },
        credentials: { 'access_token' => 'access-a', 'refresh_token' => 'refresh-a' }, credential_expires_at: 15.minutes.from_now,
        renewal_expires_at: 30.days.from_now, started_at: 2.minutes.ago, connected_at: Time.current,
        credential_digest: Inclamo::Marketplaces.account_digest('test', '101')
      )
      expect(connection.feeds.pluck(:cursor, :baseline_at)).to all(eq([nil, nil]))
    end

    it 'goes on where it stopped when its access had ended, or while it is still connected' do
      connection = connected
      connection.feeds.update_all(cursor: 'page-7', failures: 3)
      %w[code-a code-a2].each_with_index do |code, round|
        connection.refuse! if round.zero?
        before = row(connection).attributes.slice('started_at', 'connected_at', 'inbox_id', 'name')

        expect(finish(code)).to eq(:reconnected)
        expect(row(connection)).to have_attributes(status: 'connected', problem: nil, problem_at: nil, **before)
        expect(row(connection).credentials).to eq('access_token' => code.sub('code', 'access'), 'refresh_token' => code.sub('code', 'refresh'))
      end
      expect(connection.feeds.pluck(:cursor, :failures)).to all(eq(['page-7', 0]))
      expect(Inclamo::MarketplaceConnection.count).to eq(1)
    end

    it 'comes back to one connection when two returns meet' do
      before = made
      calls = 0
      # The first look of the later return finds nobody; by the time it saves, the other one has connected the account.
      allow(described_class).to receive(:earlier).and_wrap_original do |look, *given|
        calls += 1
        next look.call(*given) unless calls == 1

        finish('code-a2')
        nil
      end

      expect(finish).to eq(:reconnected)

      expect(Inclamo::MarketplaceConnection.pluck(:account_id, :status)).to eq([[account.id, 'connected']])
      expect(Inclamo::MarketplaceConnection.last.credentials).to include('access_token' => 'access-a')
      expect(Inbox.count).to eq(before[2] + 1)
    end

    it 'gets a new inbox when the earlier one was deleted' do
      connected.inbox.destroy!

      expect(finish).to eq(:connected)
      expect(Inclamo::MarketplaceConnection.sole.inbox).to be_present
    end
  end

  describe 'an account connected elsewhere on the installation' do
    let!(:elsewhere) { connected(account: create(:account)) }

    it 'is refused, by the database too, and nothing is made or changed' do
      before = [made, row(elsewhere).attributes]

      expect(finish).to eq(:connected_elsewhere)
      allow_any_instance_of(Inclamo::MarketplaceConnection).to receive(:shop_connected_once) # rubocop:disable RSpec/AnyInstance
      expect(finish).to eq(:connected_elsewhere)
      expect([made, row(elsewhere).attributes]).to eq(before)
    end

    it 'is refused to a connection that held it before, and free once it is disconnected there' do
      elsewhere.disconnect!
      ours = connected
      ours.disconnect!
      elsewhere.update!(status: 'connected', credentials: { 'access_token' => 'x' })

      expect([finish, finish(connection_id: ours.id)]).to all(eq(:connected_elsewhere))
      expect(row(ours)).to be_disconnected
      elsewhere.disconnect!
      expect(finish(connection_id: ours.id)).to eq(:reconnected)
    end
  end

  describe '"Sign in again"' do
    let!(:connection) { connected }

    it 'gives the connection its new access, whatever its state' do
      [-> {}, -> { connection.reload.refuse! }, -> { connection.reload.disconnect! }].each do |change|
        change.call

        expect(finish(connection_id: connection.id)).to eq(:reconnected)
        expect(row(connection)).to have_attributes(status: 'connected', credentials: { 'access_token' => 'access-a', 'refresh_token' => 'refresh-a' })
      end
    end

    it 'changes nothing when another account signed in, connected or not' do
      connection.refuse!
      before = [made, row(connection).attributes]

      expect(finish('code-b', connection_id: connection.id)).to eq(:another_account)
      expect([made, row(connection).attributes]).to eq(before)

      other = connected(external_account_id: '102')
      kept = row(other).attributes
      expect(finish('code-b', connection_id: connection.id)).to eq(:another_account)
      expect([row(connection).attributes, row(other).attributes]).to eq([before.last, kept])
    end

    it 'leaves the shop alone that somebody disconnected while the platform was asked' do
      allow(test_market).to receive(:shops).and_wrap_original do |shops|
        row(connection).disconnect!
        shops.call
      end

      expect(finish(connection_id: connection.id)).to eq(:state_invalid)
      expect(row(connection)).to have_attributes(status: 'disconnected', credentials: nil, credential_digest: nil)
    end

    it 'has to be started again when the shop went with its inbox, before the platform was asked or meanwhile' do
      allow(test_market).to receive(:shops).and_wrap_original do |shops|
        Inclamo::MarketplaceConnection.where(id: connection.id).destroy_all
        shops.call
      end

      expect(finish(connection_id: connection.id)).to eq(:state_invalid)
      test_market.calls.clear
      expect(finish(connection_id: connection.id)).to eq(:state_invalid)
      expect(test_market.calls).to be_empty
      expect(Inclamo::MarketplaceConnection.count).to eq(0)
    end

    it "finds no connection of another account's" do
      foreign = connected(account: create(:account), external_account_id: '102')

      expect(finish('code-b', connection_id: foreign.id)).to eq(:state_invalid)
      expect(test_market.calls).to be_empty
    end
  end

  describe 'a sign-in the platform does not confirm' do
    let!(:before) { made }

    after { expect(made).to eq(before) }

    it 'tells the seller what to do, by whose fault it is' do
      forbidden = errors::Forbidden.new('test answered 403', problem: :application_refused)
      at_exchange = { errors::Unauthorized => :code_refused, errors::Refused => :code_refused, errors::NotFound => :code_refused }
      at_check = { errors::Unauthorized => :code_refused, errors::Refused => :no_answer, errors::NotFound => :no_answer }
      both = [errors::Timeout, errors::Unavailable, errors::Unreachable, errors::InvalidResponse, errors::Throttled, errors::EgressBlocked]
             .index_with { :no_answer }.merge(errors::Forbidden => :application_refused)

      both.merge(at_exchange).each do |kind, result|
        test_market.grants = { 'code-a' => kind == errors::Forbidden ? forbidden : kind.new('test did not answer') }
        expect(finish).to eq(result), "#{kind} at the exchange"
      end
      expect(test_market.calls.map(&:first).uniq).to eq([:exchange])

      test_market.grants = { 'code-a' => test_tokens('access-a') }
      both.merge(at_check).each do |kind, result|
        test_market.failure = kind.new('test did not answer')
        expect(finish).to eq(result), "#{kind} at the check"
      end
    end

    it 'takes no account without a number' do
      test_market.shops = { 'access-a' => nil }

      expect(finish).to eq(:no_answer)
    end

    it 'gives up in time for the page to answer' do
      stub_const('Inclamo::Marketplaces::GrantedAccess::TIME_LIMIT', 0.05)
      allow(test_market).to receive(:shops) { sleep(5) }

      expect(Timeout.timeout(4) { finish }).to eq(:no_answer)
    end

    it 'does not ask once its terms are gone: the platform, the country or the encryption' do
      with_modified_env(INCLAMO_MARKETPLACES: 'prom') { expect(finish).to eq(:state_invalid) }
      expect(finish(country: 'pl')).to eq(:state_invalid)
      allow(Chatwoot).to receive(:encryption_configured?).and_return(false)
      expect(finish).to eq(:state_invalid)
      expect(test_market.calls).to be_empty
    end
  end

  it 'writes neither the code nor a token to the log' do
    lines = StringIO.new
    [Rails, ActiveRecord::Base].each { |one| allow(one).to receive(:logger).and_return(ActiveSupport::Logger.new(lines, level: :debug)) }

    finish
    finish('code-unknown')
    test_market.failure = errors::Refused.new('test answered 400')
    finish

    expect(lines.string).to include('a sign-in at test was not taken: Inclamo::Marketplaces::Error::Unauthorized')
    expect(lines.string).not_to match(/code-|access-|refresh-/)
  end
end
