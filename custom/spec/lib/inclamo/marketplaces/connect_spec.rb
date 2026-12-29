# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')
require Rails.root.join('custom/spec/support/ai_service_stubs')

# Connecting a shop on a marketplace, shown on a platform of the specs' own.
# Every key, number and name is made up.
RSpec.describe Inclamo::Marketplaces::Connect do
  include AiServiceStubs
  include_context 'with the test marketplace'

  let(:account) { create(:account) }
  let!(:administrators) { create_list(:user, 2, account: account, role: :administrator) }
  let(:given) { { platform: 'test', name: 'Example Shop', credentials: { 'token' => 'key-a' }, expires_on: '2027-03-31' } }

  before do
    create(:user, account: account, role: :agent)
    test_market.shops = { 'key-a' => '101', 'key-a2' => '101', 'key-b' => '102', 'key-c' => nil }
  end

  def connect(**changes)
    described_class.call(account: account, **given, **changes)
  end

  def refusal(**changes)
    connect(**changes)
    nil
  rescue Inclamo::Marketplaces::Refusal => e
    [e.code, e.right || e.field].compact
  end

  def made
    [Inclamo::MarketplaceConnection, Inclamo::MarketplaceFeed, Inbox, Channel::Api, InboxMember].map(&:count)
  end

  describe 'a key the platform takes' do
    it 'makes the connection, what is read of the shop and an inbox named after both' do
      freeze_time
      connection = connect(name: ' Example Shop ', credentials: { 'token' => " key-a\n", 'other' => 'left out' }).reload

      expect(connection).to have_attributes(
        account: account, platform: 'test', name: 'Example Shop', status: 'connected', external_account_id: '101',
        credentials: { 'token' => 'key-a' }, credential_expires_on: Date.new(2027, 3, 31), problem: nil,
        started_at: 2.minutes.ago, connected_at: Time.current, last_success_at: Time.current
      )
      expect(connection.feeds.pluck(:key, :next_poll_at, :baseline_at))
        .to contain_exactly(['orders', Time.current, nil], ['reviews', Time.current, nil])
      expect(connection.inbox).to have_attributes(account: account, name: 'Test Market · Example Shop', channel_type: 'Channel::Api')
      expect(connection.inbox.channel).to have_attributes(hmac_mandatory: true, webhook_url: nil)
      expect(connection.inbox.members).to match_array(administrators)
    end

    it "names the inbox as the platform is written in the account's language" do
      account.update!(locale: 'uk')
      allow(test_market).to receive(:title_in).with('uk').and_return('Тестовий Ринок')

      expect(connect.inbox.name).to eq('Тестовий Ринок · Example Shop')
    end

    it 'takes a name the database cannot hold without the characters it does not take' do
      connection = connect(name: "\u0000 Example\u0000 Shop\u0000")

      expect(connection.reload.name).to eq('Example Shop')
      expect(connection.inbox.name).to eq('Test Market · Example Shop')
    end

    it 'was asked for before anything was saved, in no transaction' do
      open_before = ActiveRecord::Base.connection.open_transactions
      seen = nil
      allow(test_market).to receive(:shops).and_wrap_original do |shops|
        seen = [ActiveRecord::Base.connection.open_transactions, made]
        shops.call
      end
      before = made

      connect

      expect(seen).to eq([open_before, before])
      expect(test_market.calls).to eq([[:check, :check, 'key-a']])
    end

    it 'leaves the inbox to the team in an account whose AI agent answers in other inboxes' do
      record = connect_ai_agent(account, [create(:inbox, account: account)])

      inbox = connect.inbox

      expect(record.reload.covers?(inbox.id)).to be(false)
      expect(inbox.agent_bot_inbox).to be_nil
    end

    it 'keeps the dialogs that told whose shop it is, and none of them waits to be read' do
      dialogs = %w[101:7 101:8].map { |id| build_dialog(id) }
      told = Inclamo::Marketplaces::Values::Identity.new(external_account_id: '101', name: nil, expires_at: nil, dialogs: dialogs)
      allow_any_instance_of(test_market).to receive(:check).and_return(told) # rubocop:disable RSpec/AnyInstance

      threads = connect.threads

      expect(threads.pluck(:site, :kind, :external_id, :last_message_at))
        .to contain_exactly(['', 'chat', '101:7', dialogs.first.last_message_at], ['', 'chat', '101:8', dialogs.first.last_message_at])
      expect(threads.shown_to_key.count).to eq(2)
      expect(threads.waiting).to be_empty
    end

    def build_dialog(id)
      Inclamo::Marketplaces::Values::ThreadSummary.new(site: nil, kind: 'chat', external_id: id, marker: nil, last_message_at: Time.utc(2026, 12, 1),
                                                       buyer: nil, subject: nil, account_id: nil, messages: nil)
    end

    it 'keeps an end the platform itself tells over the day that was typed' do
      ends = Time.utc(2027, 1, 15, 12)
      told = Inclamo::Marketplaces::Values::Identity.new(external_account_id: '101', name: nil, expires_at: ends)
      allow_any_instance_of(test_market).to receive(:check).and_return(told) # rubocop:disable RSpec/AnyInstance

      expect(connect.reload.credential_expires_at).to eq(ends)
    end
  end

  describe 'a refusal makes nothing' do
    let!(:before) { made }

    after { expect(made).to eq(before) }

    it 'for a platform the operator does not offer, or that does not exist, without asking it' do
      with_modified_env(INCLAMO_MARKETPLACES: 'prom') { expect(refusal).to eq([:platform_not_offered]) }
      with_modified_env(INCLAMO_MARKETPLACES: '') { expect(refusal(platform: 'prom')).to eq([:platform_not_offered]) }
      expect(refusal(platform: 'no-such-market')).to eq([:platform_not_offered])
      expect(refusal(platform: nil)).to eq([:platform_not_offered])
      expect(test_market.calls).to be_empty
    end

    it 'for an installation without encryption keys, without asking the platform' do
      allow(Chatwoot).to receive(:encryption_configured?).and_return(false)

      expect(refusal).to eq([:encryption_missing])
      expect(test_market.calls).to be_empty
    end

    it 'for a form that is not filled in, naming the field, without asking the platform' do
      expect(refusal(name: ' ')).to eq([:field_missing, 'name'])
      expect(refusal(name: "\u0000 ")).to eq([:field_missing, 'name'])
      expect(refusal(credentials: nil)).to eq([:field_missing, 'token'])
      expect(refusal(credentials: { 'token' => ' ', 'other' => 'x' })).to eq([:field_missing, 'token'])
      [nil, '', '31.03.2027', '2027-02-30', '2027-03-31T10:00', 20_270_331].each do |day|
        expect(refusal(expires_on: day)).to eq([:field_missing, 'credential_expires_on']), day.inspect
      end
      expect(test_market.calls).to be_empty
    end

    it 'for a key the platform does not take' do
      expect(refusal(credentials: { 'token' => 'key-unknown' })).to eq([:key_refused])
    end

    it 'for a key that lacks a right, naming it' do
      test_market.failure = Inclamo::Marketplaces::Error::Forbidden.new('test answered 403', right: :chat)

      expect(refusal).to eq([:right_missing, :chat])
    end

    it 'for a platform that says nothing about the key' do
      error = Inclamo::Marketplaces::Error
      [error::Timeout, error::Unavailable, error::Unreachable, error::InvalidResponse, error::NotFound, error::Throttled, error::EgressBlocked,
       error::Refused].each do |failure|
        test_market.failure = failure.new('test did not answer')

        expect(refusal).to eq([:no_answer]), failure.name
      end
    end
  end

  describe 'a shop that is connected already' do
    it 'is refused by its key and by its number, in the same account and in another' do
      connect
      before = made

      [account, create(:account)].each do |one|
        expect(refusal(account: one)).to eq([:connected_elsewhere])
        expect(refusal(account: one, credentials: { 'token' => 'key-a2' })).to eq([:connected_elsewhere])
      end
      expect(made).to eq(before)
    end

    it 'is known by its key alone where the platform does not tell whose it is' do
      connect(credentials: { 'token' => 'key-c' })

      expect(refusal(credentials: { 'token' => 'key-c' })).to eq([:connected_elsewhere])
    end

    it 'is refused to the later of two administrators at the same moment, by the database' do
      connect
      before = made
      # What the later one sees: no other connection when it is validated.
      allow_any_instance_of(Inclamo::MarketplaceConnection).to receive(:shop_connected_once) # rubocop:disable RSpec/AnyInstance

      expect(refusal).to eq([:connected_elsewhere])
      expect(refusal(credentials: { 'token' => 'key-a2' })).to eq([:connected_elsewhere])
      expect(made).to eq(before)
    end

    it 'does not hold back another shop of the platform' do
      connect

      expect(connect(name: 'Second Shop', credentials: { 'token' => 'key-b' })).to be_connected
    end

    it 'is free again once it was disconnected' do
      connect.disconnect!

      expect(connect).to be_connected
    end
  end

  it 'leaves nothing behind when the inbox cannot be made' do
    before = made
    allow_any_instance_of(Inbox).to receive(:add_members).and_raise('no members today') # rubocop:disable RSpec/AnyInstance

    expect { connect }.to raise_error('no members today')
    expect(made).to eq(before)
  end

  it 'writes no key and no digest to the log, whatever became of the key' do
    lines = StringIO.new
    allow(Rails).to receive(:logger).and_return(ActiveSupport::Logger.new(lines))

    digest = connect.credential_digest
    refusal
    refusal(credentials: { 'token' => 'key-unknown' })

    expect(lines.string).to include('a key of test was not taken: Inclamo::Marketplaces::Error::Unauthorized')
    expect(lines.string).not_to match(/key-a|key-unknown|#{digest}/)
  end
end
