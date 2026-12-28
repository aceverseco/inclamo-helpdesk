# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

RSpec.describe Inclamo::MarketplaceConnection do
  include_context 'with the test marketplace'

  let(:key) { { 'token' => 'marketplace-key-for-specs' } }

  def row(record)
    described_class.connection.select_one("SELECT * FROM inclamo_marketplace_connections WHERE id = #{record.id}")
  end

  describe 'the key' do
    it 'is encrypted at rest, and no column of the row holds it' do
      record = create(:inclamo_marketplace_connection, credentials: key)

      expect(row(record).values.join(' ')).not_to include('marketplace-key-for-specs')
      expect(row(record)['credentials']).to be_present
      expect(record.reload.credentials).to eq(key)
    end

    it 'is never printed, nor is its digest' do
      record = create(:inclamo_marketplace_connection, credentials: key)

      expect("#{record.inspect} #{record.pretty_inspect}").not_to match(/marketplace-key-for-specs|#{record.credential_digest}/)
    end

    it 'is kept as it was meant, not as it was pasted' do
      record = create(:inclamo_marketplace_connection, credentials: { token: " marketplace-key-for-specs\n", other: '' })

      expect(record.credentials).to eq(key)
      expect(record.reload.credentials).to eq(key)
    end

    it 'is refused on an installation without encryption keys' do
      allow(Chatwoot).to receive(:encryption_configured?).and_return(false)

      expect(build(:inclamo_marketplace_connection)).not_to be_valid
      expect(build(:inclamo_marketplace_connection).tap(&:validate).errors.details[:base]).to include(error: :encryption_missing)
    end

    it 'brings its digest along, and another key another one' do
      record = create(:inclamo_marketplace_connection, credentials: key)
      first = record.credential_digest

      record.update!(credentials: { 'token' => 'another-key-for-specs' })

      expect(first).to eq(Inclamo::Marketplaces.credential_digest('prom', key))
      expect(record.reload.credential_digest).to eq(Inclamo::Marketplaces.credential_digest('prom', { 'token' => 'another-key-for-specs' }))
      expect(record.credential_digest).not_to eq(first)
    end

    it 'leaves the digest alone where a sign-in brings tokens and there is no form' do
      test_market.signs_in = true
      record = create(:inclamo_marketplace_connection, platform: 'test', credentials: { 'access_token' => 'first' },
                                                       credential_digest: 'of-the-account')

      record.update!(credentials: { 'access_token' => 'second' })

      expect(record.reload.credential_digest).to eq('of-the-account')
    end
  end

  it 'gives back the day the key ends as it was entered' do
    record = create(:inclamo_marketplace_connection, credential_expires_on: Date.new(2027, 3, 31))

    expect(record.reload.credential_expires_on).to eq(Date.new(2027, 3, 31))
    expect(record.credential_expires_at).to be > Time.utc(2027, 3, 31, 23, 59)
    record.update!(credential_expires_on: nil)
    expect(record.reload).to have_attributes(credential_expires_on: nil, credential_expires_at: nil)
  end

  it 'asks for a name and a platform this version knows' do
    expect(build(:inclamo_marketplace_connection, name: ' ')).not_to be_valid
    expect(build(:inclamo_marketplace_connection, platform: 'no-such-market')).not_to be_valid
  end

  describe 'a shop is connected once on the installation' do
    let!(:first) { create(:inclamo_marketplace_connection, credentials: key, external_account_id: '500') }

    it 'refuses the same key, in another account too' do
      second = build(:inclamo_marketplace_connection, credentials: key)

      expect(second).not_to be_valid
      expect(second.errors.details[:credential_digest]).to include(error: :connected_elsewhere)
      expect { second.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'refuses another key of the same shop where its number is known' do
      second = build(:inclamo_marketplace_connection, external_account_id: '500')

      expect(second).not_to be_valid
      expect(second.errors.details[:external_account_id]).to include(error: :connected_elsewhere)
      expect { second.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'takes shops whose number is not known, and the same key and number of another platform' do
      create_list(:inclamo_marketplace_connection, 2, external_account_id: nil)

      expect(create(:inclamo_marketplace_connection, platform: 'test', credentials: key, external_account_id: '500')).to be_connected
    end

    it 'still holds the shop when the platform refused its key' do
      first.update!(status: 'refused')

      expect(build(:inclamo_marketplace_connection, credentials: key)).not_to be_valid
      expect(described_class.live).to contain_exactly(first)
    end

    it 'lets go of it once it is disconnected' do
      first.disconnect!

      expect(create(:inclamo_marketplace_connection, credentials: key, external_account_id: '500')).to be_connected
      expect(described_class.live).not_to include(first)
      expect(first.update!(status: 'disconnected', name: 'Renamed')).to be(true)
      expect { first.update!(status: 'connected') }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  describe '#disconnect!' do
    let(:connection) do
      create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, :refused, credentials: key, external_account_id: '500',
                                                                                  credential_expires_on: 5.days.from_now.to_date)
    end

    it 'erases the key and what is known of it, and keeps the shop and its inbox' do
      inbox = connection.inbox

      connection.disconnect!

      expect(row(connection)).to include('credentials' => nil, 'credential_digest' => nil, 'credential_expires_at' => nil,
                                         'renewal_expires_at' => nil)
      expect(connection.reload).to be_disconnected
      expect(connection).to have_attributes(inbox: inbox, external_account_id: '500', problem: nil, disconnected_at: be_present)
      expect(connection.feeds.count).to eq(1)
    end

    it 'keeps the first time when it is asked twice' do
      connection.disconnect!
      first = connection.reload.disconnected_at

      travel_to(1.hour.from_now) { described_class.find(connection.id).disconnect! }

      expect(connection.reload.disconnected_at).to eq(first)
    end

    it 'works for a platform this version no longer knows' do
      connection.update_columns(platform: 'no-such-market')

      expect(described_class.find(connection.id).disconnect!).to be_disconnected
    end
  end

  describe '#refuse!' do
    it 'stops a connected shop, keeps what it was read with, and says why' do
      record = create(:inclamo_marketplace_connection, :signed_in, :with_inbox, :with_feeds)
      kept = row(record).slice('credentials', 'credential_digest', 'external_account_id', 'inbox_id', 'started_at')

      record.refuse!

      expect(row(record)).to include('status' => 'refused', 'problem' => 'key_refused', 'problem_at' => be_present, **kept)
      expect(record.feeds.count).to eq(1)
    end

    it 'leaves a shop alone that was disconnected meanwhile, or stopped for another reason' do
      gone = create(:inclamo_marketplace_connection)
      stopped = create(:inclamo_marketplace_connection, :refused, problem: 'connected_elsewhere')
      described_class.find(gone.id).disconnect!

      expect(gone.refuse!).to have_attributes(status: 'disconnected', problem: nil)
      expect(stopped.refuse!.reload.problem).to eq('connected_elsewhere')
    end
  end

  it 'erases the access of an account that signed in, and keeps its country' do
    record = create(:inclamo_marketplace_connection, :signed_in)
    expect(row(record)['credentials']).not_to match(/access-for-specs|refresh-for-specs/)

    record.disconnect!

    expect(row(record)).to include('credentials' => nil, 'credential_digest' => nil, 'credential_expires_at' => nil, 'renewal_expires_at' => nil)
    expect(record.country).to eq('ua')
    expect(build(:inclamo_marketplace_connection).country).to be_nil
  end

  it 'takes its feeds along, and goes with its account' do
    connection = create(:inclamo_marketplace_connection, :with_feeds)
    other = create(:inclamo_marketplace_connection, :with_feeds)

    connection.destroy!
    Account.where(id: other.account_id).delete_all

    expect([described_class.count, Inclamo::MarketplaceFeed.count]).to eq([0, 0])
  end
end
