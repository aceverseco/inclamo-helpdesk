# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

# Another key for a shop that was connected. Every key, number and name is made up.
RSpec.describe Inclamo::Marketplaces::ReplaceCredentials do
  include_context 'with the test marketplace'

  let(:account) { create(:account) }
  let(:connection) do
    create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, account: account, platform: 'test', credentials: { 'token' => 'key-a' },
                                                                      external_account_id: '101', started_at: 3.days.ago, connected_at: 3.days.ago,
                                                                      credential_expires_on: Date.new(2027, 1, 31))
  end
  let(:kept) { %w[inbox_id name external_account_id started_at connected_at] }

  before do
    test_market.shops = { 'key-a' => '101', 'key-a2' => '101', 'key-b' => '102', 'key-c' => nil }
    connection.feeds.update_all(cursor: 'page-7', baseline_at: 2.days.ago, failures: 4, problem: 'no_answer', next_poll_at: 15.minutes.from_now)
  end

  def replace(token, day: '2027-06-30', record: connection)
    described_class.call(connection: record, credentials: { 'token' => token }, expires_on: day)
  end

  # As a request finds the shop: read anew each time.
  def refusal(token, record: Inclamo::MarketplaceConnection.find(connection.id), **)
    replace(token, record: record, **)
    nil
  rescue Inclamo::Marketplaces::Refusal => e
    [e.code, e.right || e.field].compact
  end

  # The row as it is stored, without what a look at it would change.
  def row(record = connection)
    Inclamo::MarketplaceConnection.find(record.id).attributes
  end

  describe 'a key of the same shop' do
    it 'takes the place of the old one, with its own end; the inbox and the reading stay' do
      before = row

      expect(replace('key-a2')).to eq(connection)

      expect(row.slice(*kept)).to eq(before.slice(*kept))
      expect(connection.reload).to have_attributes(status: 'connected', credentials: { 'token' => 'key-a2' },
                                                   credential_expires_on: Date.new(2027, 6, 30))
      expect(connection.feeds.pluck(:cursor, :cursor_at_key, :failures, :problem)).to all(eq(['page-7', 'page-7', 0, nil]))
      expect(connection.key_entered_at).to be_within(1.minute).of(Time.current)
      expect(connection.feeds.where(baseline_at: nil)).to be_empty
      expect(connection.feeds.maximum(:next_poll_at)).to be <= Time.current
    end

    it 'cannot be connected a second time, and the old key is free' do
      replace('key-a2')
      other = ->(token) { build(:inclamo_marketplace_connection, platform: 'test', credentials: { 'token' => token }) }

      expect(other.call('key-a2')).not_to be_valid
      expect(other.call('key-a')).to be_valid
    end

    it 'is taken when the platform does not tell whose it is; the number known before stays' do
      replace('key-c')

      expect(connection.reload).to have_attributes(credentials: { 'token' => 'key-c' }, external_account_id: '101')
    end

    it 'may be the same key again, and tells the number that was not known' do
      connection.update!(external_account_id: nil)

      expect(replace('key-a')).to be_connected
      expect(connection.reload.external_account_id).to eq('101')
    end

    it 'leaves the dialogs that are here as they are, but for the key they were shown to, and keeps the others it names' do
      waiting = create(:inclamo_marketplace_thread, connection: connection, site: '', external_id: '101:7', seen_marker: 'm2', read_marker: 'm1')
      dialogs = %w[101:7 101:8].map do |id|
        Inclamo::Marketplaces::Values::ThreadSummary.new(site: nil, kind: 'chat', external_id: id, marker: nil, last_message_at: 1.year.ago,
                                                         buyer: nil, subject: nil, account_id: nil, messages: nil)
      end
      told = Inclamo::Marketplaces::Values::Identity.new(external_account_id: '101', name: nil, expires_at: nil, dialogs: dialogs)
      allow_any_instance_of(test_market).to receive(:check).and_return(told) # rubocop:disable RSpec/AnyInstance

      expect { replace('key-a2') }.not_to(change { waiting.reload.attributes.except('shown_at', 'updated_at') })

      expect(connection.threads.pluck(:external_id)).to contain_exactly('101:7', '101:8')
      expect(connection.threads.waiting).to contain_exactly(waiting)
      expect(connection.threads.shown_to_key.count).to eq(2)
    end

    it 'takes a platform that is no longer offered' do
      with_modified_env(INCLAMO_MARKETPLACES: '') { expect(replace('key-a2')).to be_connected }
    end
  end

  it 'takes up a shop whose key the platform refused where it stopped' do
    connection.update!(status: 'refused', problem: 'key_refused', problem_at: 1.day.ago)
    before = row

    replace('key-a2')

    expect(row.slice(*kept)).to eq(before.slice(*kept))
    expect(connection.reload).to have_attributes(status: 'connected', problem: nil, problem_at: nil)
    expect(connection.feeds.pluck(:cursor)).to all(eq('page-7'))
  end

  it 'brings a disconnected shop back to its inbox and starts reading anew' do
    freeze_time
    inbox = connection.inbox
    connection.disconnect!

    expect(replace('key-a')).to be_connected

    expect(connection.reload).to have_attributes(inbox: inbox, started_at: 2.minutes.ago, connected_at: Time.current, disconnected_at: nil,
                                                 credentials: { 'token' => 'key-a' }, credential_expires_on: Date.new(2027, 6, 30))
    expect(connection.key_entered_at).to eq(Time.current)
    expect(connection.feeds.pluck(:key, :cursor, :cursor_at_key, :baseline_at))
      .to contain_exactly(['orders', nil, nil, nil], ['reviews', nil, nil, nil])
  end

  describe 'the dialogs that were waiting to be read' do
    let!(:waiting) { create(:inclamo_marketplace_thread, connection: connection, seen_marker: '7', read_marker: '5', failures: 2) }

    it 'still wait with another key for a shop that was read all the time or whose key was refused' do
      replace('key-a2')
      expect(waiting.reload).to be_waiting
      connection.refuse!
      replace('key-a')
      expect(waiting.reload).to be_waiting
    end

    # Not every platform says when the message they wait for was written.
    it 'are as if they had never been seen for a shop that comes back after a disconnection' do
      waiting.update!(last_message_at: 3.minutes.ago)
      never_dated = create(:inclamo_marketplace_thread, connection: connection, last_message_at: nil)
      other = create(:inclamo_marketplace_thread)
      connection.disconnect!

      replace('key-a')

      expect([waiting.reload, never_dated.reload])
        .to all(have_attributes(seen_marker: nil, read_marker: nil, failures: 0, read_after: nil, waiting?: false))
      expect(other.reload).to be_waiting
    end

    it 'still wait where somebody wrote after the moment from which messages are new, and are read at once' do
      waiting.update!(last_message_at: 1.minute.ago, read_after: 10.minutes.from_now)
      connection.disconnect!

      replace('key-a')

      expect(connection.reload.started_at).to be < waiting.last_message_at
      expect(waiting.reload).to be_waiting.and(have_attributes(failures: 0, read_after: nil))
    end
  end

  describe 'a key that is not taken leaves the shop as it was' do
    let!(:before) { row }

    after { expect(row).to eq(before) }

    it 'when the platform refuses it, a right is missing or there is no answer' do
      expect(refusal('key-unknown')).to eq([:key_refused])
      test_market.failure = Inclamo::Marketplaces::Error::Forbidden.new('test answered 403', right: :chat)
      expect(refusal('key-a2')).to eq([:right_missing, :chat])
      test_market.failure = Inclamo::Marketplaces::Error::Timeout.new('test did not answer')
      expect(refusal('key-a2')).to eq([:no_answer])
    end

    it 'when it is of another shop, connected or not' do
      expect(refusal('key-b')).to eq([:another_shop])
      create(:inclamo_marketplace_connection, platform: 'test', credentials: { 'token' => 'key-b' }, external_account_id: '102')
      expect(refusal('key-b')).to eq([:another_shop])
    end

    it 'when it is already the key of another connection' do
      create(:inclamo_marketplace_connection, platform: 'test', credentials: { 'token' => 'key-c' })
      expect(refusal('key-c')).to eq([:connected_elsewhere])

      allow_any_instance_of(Inclamo::MarketplaceConnection).to receive(:shop_connected_once) # rubocop:disable RSpec/AnyInstance
      expect(refusal('key-c')).to eq([:connected_elsewhere])
    end

    it 'when the installation has no encryption keys, or the day is missing or is none' do
      expect(refusal('key-a2', day: nil)).to eq([:field_missing, 'credential_expires_on'])
      expect(refusal('key-a2', day: 'soon')).to eq([:field_missing, 'credential_expires_on'])
      allow(Chatwoot).to receive(:encryption_configured?).and_return(false)
      expect(refusal('key-a2')).to eq([:encryption_missing])
      expect(test_market.calls).to be_empty
    end
  end

  it 'refuses a disconnected shop a key of another one, and a shop connected anew elsewhere' do
    connection.disconnect!
    expect(refusal('key-b')).to eq([:another_shop])

    create(:inclamo_marketplace_connection, platform: 'test', credentials: { 'token' => 'key-a' }, external_account_id: '101')
    expect(refusal('key-a')).to eq([:connected_elsewhere])
    expect(connection.reload).to be_disconnected
  end

  describe 'a shop disconnected while the platform was asked' do
    # What another administrator does before the platform answers.
    def meanwhile
      allow(test_market).to receive(:shops).and_wrap_original do |shops|
        yield Inclamo::MarketplaceConnection.find(connection.id)
        shops.call
      end
    end

    it 'stays disconnected, and the key is not kept' do
      meanwhile(&:disconnect!)

      expect(replace('key-a2')).to be_disconnected

      expect(test_market.calls.size).to eq(1)
      expect(connection.reload).to have_attributes(status: 'disconnected', credentials: nil, credential_digest: nil, disconnected_at: be_present)
      expect(connection.feeds.pluck(:next_poll_at)).to all(be > 10.minutes.from_now)
    end

    it 'stays so also when it was connected again just before that' do
      connection.disconnect!
      meanwhile do |shop|
        shop.update!(status: 'connected', credentials: { 'token' => 'key-a' }, disconnected_at: nil)
        shop.disconnect!
      end

      expect(replace('key-a2')).to be_disconnected
    end
  end

  it 'finds nothing when the inbox was deleted while the platform was asked' do
    stale = Inclamo::MarketplaceConnection.find(connection.id)
    connection.inbox.destroy!

    expect { replace('key-a2', record: stale) }.to raise_error(ActiveRecord::RecordNotFound)
    expect(Inclamo::MarketplaceConnection.count).to eq(0)
  end

  describe 'only the day' do
    def change_day(record, day, credentials: nil)
      described_class.call(connection: record, credentials: credentials, expires_on: day, day_given: true)
    end

    it 'is kept without asking the platform' do
      before = row

      change_day(connection, '2027-09-30', credentials: { 'token' => ' ' })

      expect(connection.reload.credential_expires_on).to eq(Date.new(2027, 9, 30))
      expect(row.except('credential_expires_at', 'updated_at')).to eq(before.except('credential_expires_at', 'updated_at'))
      expect(test_market.calls).to be_empty
    end

    it 'is taken off where the platform does not ask for it' do
      prom = create(:inclamo_marketplace_connection, credential_expires_on: Date.new(2027, 1, 31))

      expect(change_day(prom, nil).reload.credential_expires_on).to be_nil
      expect { change_day(connection, nil) }.to raise_error(Inclamo::Marketplaces::Refusal) { |e| expect(e.field).to eq('credential_expires_on') }
    end

    it 'is not enough for a shop that has stopped, nor is an empty form for any' do
      connection.update!(status: 'refused')
      expect { change_day(connection, '2027-09-30') }.to raise_error(Inclamo::Marketplaces::Refusal) { |e| expect(e.field).to eq('token') }
      connection.disconnect!
      expect { change_day(connection, '2027-09-30') }.to raise_error(Inclamo::Marketplaces::Refusal) { |e| expect(e.field).to eq('token') }
      prom = create(:inclamo_marketplace_connection)
      expect { described_class.call(connection: prom, credentials: nil) }
        .to raise_error(Inclamo::Marketplaces::Refusal) { |e| expect([e.code, e.field]).to eq([:field_missing, 'token']) }
    end

    it 'is not written to a shop that was disconnected meanwhile' do
      stale = Inclamo::MarketplaceConnection.find(connection.id)
      connection.disconnect!

      expect(change_day(stale, '2027-09-30')).to be_disconnected
      expect(connection.reload.credential_expires_at).to be_nil
    end
  end

  it 'says of a platform this version does not know that it is not offered' do
    connection.update_columns(platform: 'no-such-market')

    expect(refusal('key-a2')).to eq([:platform_not_offered])
  end
end
