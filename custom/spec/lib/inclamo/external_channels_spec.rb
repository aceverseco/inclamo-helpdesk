# frozen_string_literal: true

require 'rails_helper'

# Which inbox belongs to an external channel, shown on TikTok Shop, the
# registry's first entry; the marketplaces' is in marketplaces/external_channel_spec.rb.
# Every id and name is made up.
RSpec.describe Inclamo::ExternalChannels do
  let(:account) { create(:account) }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
  let(:api_inbox) { create(:channel_api, account: account).inbox }
  let(:website) { create(:inbox, account: account) }

  def queries(&)
    seen = []
    counter = ->(*, payload) { seen << payload[:sql] unless payload[:name] == 'SCHEMA' || payload[:cached] }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &)
    seen
  end

  describe '.for' do
    it "answers with TikTok Shop's entry for the inbox of a connected shop" do
      entry = described_class.for(connection.inbox)

      expect(entry).to have_attributes(platform: 'tiktok_shop', send_service: Inclamo::TiktokShop::SendService,
                                       store_refusal: 'tiktok_shop_conversation', panel_state: 'tiktok_shop')
      expect(entry.channel(create(:conversation, account: account, inbox: connection.inbox))).to eq('tiktok_shop')
    end

    it 'holds nothing back in a TikTok Shop inbox' do
      asked = %i[greeting out_of_office auto_resolve survey start_conversation]

      expect(asked.map { |what| described_class.for(connection.inbox).allows?(what) }).to all(be(true))
    end

    it 'still knows the inbox once the shop is disconnected' do
      connection.disconnect!('disconnected', hand_over: false)

      expect(described_class.for(connection.inbox)&.platform).to eq('tiktok_shop')
    end

    it 'answers nil for a plain API inbox, also one whose attribute names a channel' do
      api_inbox.channel.update!(additional_attributes: { 'inclamo_channel' => 'tiktok_shop' })

      expect(described_class.for(api_inbox)).to be_nil
    end

    it 'answers nil for an inbox of another type without a query, and for none' do
      inbox = website

      expect(queries { expect(described_class.for(inbox)).to be_nil }).to be_empty
      expect(described_class.for(nil)).to be_nil
    end

    it 'costs a plain API inbox one query for each provider' do
      inbox = api_inbox

      expect(queries { described_class.for(inbox) }.size).to eq(described_class::PROVIDERS.size)
    end
  end

  describe '.of_conversation' do
    it "goes by the conversation's inbox, not by what is written on the conversation" do
      real = create(:conversation, account: account, inbox: connection.inbox, custom_attributes: {})
      written = create(:conversation, account: account, inbox: api_inbox, custom_attributes: { 'inclamo_channel' => 'tiktok_shop' })

      expect(described_class.of_conversation(real)&.platform).to eq('tiktok_shop')
      expect(described_class.of_conversation(written)).to be_nil
      expect(described_class.of_conversation(nil)).to be_nil
    end
  end

  describe '.buyer?' do
    let(:contact) { create(:contact, account: account) }

    it 'knows a contact by any of its inboxes' do
      create(:contact_inbox, contact: contact, inbox: website)
      expect(described_class.buyer?(contact)).to be(false)

      create(:contact_inbox, contact: contact, inbox: connection.inbox, source_id: '7000000000000000001')
      expect(described_class.buyer?(contact)).to be(true)
    end

    it 'is false for a contact that is not saved, and for none' do
      expect(described_class.buyer?(Contact.new)).to be(false)
      expect(described_class.buyer?(nil)).to be(false)
    end
  end

  # An unknown name, or an answer left out, would break every reply.
  describe 'the providers' do
    it 'answer every question of the registry' do
      described_class.providers.each do |provider|
        expect(provider).to respond_to(:for_inbox, :buyer?)
        answers = %i[platform channel send_service store_refusal panel_state allows? inbox_deleted!]
        expect(provider.public_instance_methods).to include(*answers), provider.name
      end
    end
  end

  describe 'deleting the inbox' do
    it "erases the shop's tokens before the inbox goes" do
      shop = connection
      shop.inbox.destroy!

      expect(shop.reload).to have_attributes(status: 'disconnected', access_token: nil, refresh_token: nil)
    end

    it 'does nothing for another inbox' do
      shop = connection
      api_inbox.destroy!

      expect(shop.reload.status).to eq('connected')
    end
  end
end
