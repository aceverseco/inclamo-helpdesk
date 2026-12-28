# frozen_string_literal: true

require 'rails_helper'

# Whose address a storefront inbox carries, and what naming another one does
# (capability app-storefront-chat).
RSpec.describe Inclamo::Provisioning::StorefrontAddress do
  let(:account) { create(:account) }
  let(:shopify) { 'https://example-store.myshopify.com' }
  let(:channel) { create(:channel_widget, account: account, website_url: shopify) }
  let(:inbox) { channel.inbox }
  let!(:row) { Inclamo::ProvisionedAccount.create!(shop_domain: 'example-store.myshopify.com', account: account, storefront_inbox: inbox) }

  def name!(address)
    row.with_lock { described_class.name!(row, address) }
  end

  describe '.name!' do
    it 'replaces the Shopify address the inbox was created with, and keeps the address on the row' do
      result = name!('https://maple.example')

      expect(result).to have_attributes(outcome: 'changed', carried: shopify, named: 'https://maple.example', inbox: inbox)
      expect(channel.reload.website_url).to eq('https://maple.example')
      expect(row.reload.storefront_url).to eq('https://maple.example')
    end

    it 'replaces the address last named, and goes back to the Shopify address' do
      name!('https://maple.example')

      expect(name!('https://maple.example.org').outcome).to eq('changed')
      expect(channel.reload.website_url).to eq('https://maple.example.org')
      expect(name!(shopify).outcome).to eq('changed')
      expect(channel.reload.website_url).to eq(shopify)
      expect(row.reload.storefront_url).to eq(shopify)
    end

    it 'changes nothing when the inbox carries the address already, and then knows it for the store\'s' do
      channel.update!(website_url: 'https://maple.example')

      expect { expect(name!('https://maple.example').outcome).to eq('right') }.not_to(change { channel.reload.updated_at })

      expect(name!('https://maple.example.org').outcome).to eq('changed')
    end

    it 'keeps every address the team wrote, however near to the store\'s' do
      name!('https://maple.example')

      ['https://workshop.example', 'https://maple.example/en', 'maple.example', 'https://maple.example/', 'https://Maple.example',
       "#{shopify}/pages/contact", 'example-store.myshopify.com'].each do |text|
        channel.update!(website_url: text)

        expect(name!('https://maple.example')).to have_attributes(outcome: 'kept', carried: text, named: 'https://maple.example'), text
        expect(channel.reload.website_url).to eq(text)
      end
    end

    it 'remembers the address it could not give, so the inbox follows the store again once it carries that one' do
      channel.update!(website_url: 'https://workshop.example')
      name!('https://maple.example')
      expect(row.reload.storefront_url).to eq('https://maple.example')

      channel.update!(website_url: 'https://maple.example')

      expect(name!('https://maple.example.org').outcome).to eq('changed')
    end

    it 'remembers the address of a store whose team deleted the inbox' do
      inbox.destroy!

      expect(name!('https://maple.example')).to have_attributes(outcome: 'no_inbox', inbox: nil)
      expect(row.reload.storefront_url).to eq('https://maple.example')
    end

    it 'changes nothing else of the inbox or its channel' do
      inbox.update!(name: 'The workshop', greeting_enabled: true, greeting_message: 'Hello')
      channel.update!(widget_color: '#0f766e', allowed_domains: 'maple.example')
      before = [inbox.reload.attributes, channel.reload.attributes.except('website_url', 'updated_at')]

      name!('https://maple.example')

      expect([inbox.reload.attributes, channel.reload.attributes.except('website_url', 'updated_at')]).to eq(before)
    end

    # The administrator's save is written past the models, between the reading
    # of the address and its replacement.
    it 'leaves the address an administrator saves at the same moment' do
      allow(Channel::WebWidget).to receive(:where).and_wrap_original do |original, *args|
        if args.first.is_a?(Hash) && args.first.key?(:website_url)
          ActiveRecord::Base.connection.exec_update(
            "UPDATE channel_web_widgets SET website_url = 'https://workshop.example' WHERE id = #{Integer(channel.id)}"
          )
        end
        original.call(*args)
      end

      result = name!('https://maple.example')

      expect(result).to have_attributes(outcome: 'kept', carried: 'https://workshop.example')
      expect(channel.reload.website_url).to eq('https://workshop.example')
    end
  end

  describe '.announce' do
    it 'has the dashboards of the account read the inbox list again, only when the address changed' do
      account.update_cache_key('inbox')
      changed = name!('https://maple.example')
      right = name!('https://maple.example')
      channel.update!(website_url: 'https://workshop.example')
      kept = name!('https://maple.example.org')

      travel 1.minute do
        expect do
          described_class.announce(right)
          described_class.announce(kept)
          described_class.announce(nil)
        end.not_to(change { account.cache_keys[:inbox] })
        expect { described_class.announce(changed) }.to(change { account.cache_keys[:inbox] })
      end
    end
  end

  describe '.origin' do
    it 'keeps the origin of an HTTPS address' do
      {
        'https://maple.example' => 'https://maple.example',
        ' HTTPS://staff:secret@Maple.Example:443/collections?sort=price#top ' => 'https://maple.example',
        'https://maple.example:8443/en' => 'https://maple.example:8443'
      }.each { |given, origin| expect(described_class.origin(given)).to eq(origin) }
    end

    it 'refuses anything else, and an address longer than the inbox can hold' do
      [nil, '', 42, 'maple.example', 'http://maple.example', 'https://', 'https:///en', 'https://maple oak.example',
       "https://maple.example/#{'a' * 2100}", "https://#{'a' * 250}.example"].each do |given|
        expect(described_class.origin(given)).to be_nil, given.inspect
      end
    end
  end

  describe '.shopify_host' do
    it 'is the store\'s permanent host while the inbox carries the address last named' do
      expect(described_class.shopify_host(inbox)).to be_nil

      name!('https://maple.example')
      expect(described_class.shopify_host(inbox.reload)).to eq('example-store.myshopify.com')

      channel.update!(website_url: 'https://workshop.example')
      expect(described_class.shopify_host(inbox.reload)).to be_nil
    end

    it 'is nil for an inbox that is no storefront inbox, and for none' do
      other = create(:channel_widget, account: account, website_url: 'https://maple.example').inbox
      name!('https://maple.example')

      expect(described_class.shopify_host(other)).to be_nil
      expect(described_class.shopify_host(nil)).to be_nil
    end
  end
end
