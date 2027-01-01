# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

# What the shared places of the helpdesk are told of a marketplace's inbox.
# Every key, number and name is made up.
RSpec.describe Inclamo::Marketplaces::ExternalChannel do
  include_context 'with the test marketplace'

  let(:account) { create(:account) }
  let(:connection) { create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, account: account) }
  let(:entry) { Inclamo::ExternalChannels.for(connection.inbox) }

  it "is the registry's entry for the inbox of a shop, connected now or before" do
    expect(entry).to be_a(described_class)
    expect(entry).to have_attributes(platform: 'prom', send_service: Inclamo::Marketplaces::SendService,
                                     store_refusal: 'marketplace_conversation', panel_state: 'marketplace')
    expect(entry.channel(build(:conversation, inbox: connection.inbox))).to eq('prom')

    connection.disconnect!
    expect(Inclamo::ExternalChannels.for(connection.inbox)&.platform).to eq('prom')
  end

  it 'tells the channel and the name by the site of the dialog, where a platform has several' do
    conversation = create(:conversation, account: account, inbox: connection.inbox)
    allow(Inclamo::Marketplaces::Adapters::Prom).to receive(:channel) { |site| ['prom', site].compact.join('-') }
    allow(Inclamo::Marketplaces::Adapters::Prom).to receive(:title) { |site = nil| ['Prom', site].compact.join(' ') }
    expect(entry.channel(conversation)).to eq('prom')

    create(:inclamo_marketplace_thread, connection: connection, site: 'other', conversation: conversation)

    expect(entry.channel(conversation)).to eq('prom-other')
    expect(entry.panel(conversation).dig(:marketplace, :title)).to eq('Prom other')
  end

  it 'is not for a plain API inbox' do
    expect(Inclamo::ExternalChannels.for(create(:channel_api, account: account).inbox)).to be_nil
  end

  it "knows the shop's buyers" do
    contact = create(:contact, account: account)
    expect(described_class.buyer?(contact)).to be(false)

    create(:contact_inbox, contact: contact, inbox: connection.inbox)
    expect(Inclamo::ExternalChannels.buyer?(contact)).to be(true)
  end

  describe '#allows?' do
    let(:strict) { Inclamo::ExternalChannels.for(create(:inclamo_marketplace_connection, :with_inbox, platform: 'test').inbox) }

    it 'lets the automatic texts the platform takes leave' do
      expect(%i[greeting out_of_office auto_resolve].map { |text| entry.allows?(text) }).to eq([true, true, true])
      expect(%i[greeting out_of_office auto_resolve].map { |text| strict.allows?(text) }).to eq([true, false, false])
    end

    it 'never lets a survey leave or a conversation be started, whatever the platform' do
      expect([entry, strict].product(%i[survey start_conversation]).map { |one, what| one.allows?(what) }).to all(be(false))
    end
  end

  it 'answers for a platform this version does not know, and allows nothing there' do
    connection.update_columns(platform: 'no-such-market')

    expect(entry).to have_attributes(platform: 'no-such-market', panel_state: 'marketplace')
    expect(entry.channel(nil)).to eq('no-such-market')
    expect(entry.allows?(:greeting)).to be(false)
  end

  describe 'deleting the inbox' do
    it 'deletes the connection with its key and its feeds, and the same key connects again' do
      test_market.shops = { 'key-a' => '101' }
      connect = lambda do
        Inclamo::Marketplaces::Connect.call(account: account, platform: 'test', name: 'Example Shop',
                                            credentials: { 'token' => 'key-a' }, expires_on: '2027-03-31')
      end
      first = connect.call
      expect(first.feeds.count).to eq(2)

      first.inbox.destroy!

      expect(Inclamo::MarketplaceConnection.where(id: first.id)).to be_empty
      expect(Inclamo::MarketplaceFeed.where(connection_id: first.id)).to be_empty
      expect(connect.call).to be_connected
    end

    it 'does the same for a shop disconnected before, and leaves the other shops alone' do
      other = create(:inclamo_marketplace_connection, :with_inbox, account: account)
      connection.disconnect!

      connection.inbox.destroy!
      create(:channel_api, account: account).inbox.destroy!

      expect(Inclamo::MarketplaceConnection.all).to contain_exactly(other)
    end

    it "locks the shop's row before its feeds and dialogs, as the replacing of a key does, so that neither waits for the other" do
      inbox = connection.inbox
      asked = []
      record = ->(*, payload) { asked << payload[:sql] if payload[:sql].match?(/\ADELETE|FOR UPDATE/) }

      ActiveSupport::Notifications.subscribed(record, 'sql.active_record') { inbox.destroy! }

      ours = asked.grep(/inclamo_marketplace/)
      expect(ours).to match([/FROM "inclamo_marketplace_connections" .* FOR UPDATE/, /\ADELETE FROM "inclamo_marketplace_feeds"/,
                             /\ADELETE FROM "inclamo_marketplace_threads"/, /\ADELETE FROM "inclamo_marketplace_connections"/])
    end

    it 'goes on when the connection went meanwhile' do
      entry
      Inclamo::MarketplaceConnection.find(connection.id).destroy!

      expect { entry.inbox_deleted! }.not_to raise_error
    end
  end
end
