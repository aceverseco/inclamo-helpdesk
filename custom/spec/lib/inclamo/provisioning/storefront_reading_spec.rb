# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/provisioning_requests')
require Rails.root.join('custom/spec/support/store_key_stubs')

# The store's primary domain, read from Shopify and named for its storefront
# inbox (capability app-storefront-chat).
RSpec.describe Inclamo::Provisioning::StorefrontReading do
  include_context 'with the store app for keys'

  let(:store) { StoreKeyStubs::STORE }
  let(:account) { provisioned_account }
  let(:row) { Inclamo::ProvisionedAccount.find_by!(account_id: account.id) }
  let(:channel) { create(:channel_widget, account: account, website_url: "https://#{store}") }
  let!(:connection) { app_key_connection(account) }

  before { row.update!(storefront_inbox: channel.inbox) }

  def stub_domain(host: 'maple.example', domain: store, **answer)
    data = { shop: { myshopifyDomain: domain, primaryDomain: host && { host: host } } }
    stub_shopify('shop_domain', **(answer.presence || { data: data }))
  end

  def read
    described_class.new(row).call
  end

  def expect_unread(reason)
    result = nil
    expect { result = read }.to(not_change { channel.reload.website_url }.and(not_change { row.reload.storefront_url }))
    expect(result).to have_attributes(outcome: 'unread', reason: reason)
  end

  it 'gives the inbox the store\'s own domain, without a request from the app' do
    asked = stub_domain

    expect(read).to have_attributes(outcome: 'changed', named: 'https://maple.example')

    expect(channel.reload.website_url).to eq('https://maple.example')
    expect(row.reload.storefront_url).to eq('https://maple.example')
    expect(asked).to have_been_requested.once
    expect(read.outcome).to eq('right')
  end

  it 'leaves the address the team set' do
    stub_domain
    channel.update!(website_url: 'https://workshop.example')

    expect(read).to have_attributes(outcome: 'kept', carried: 'https://workshop.example', named: 'https://maple.example')
    expect(channel.reload.website_url).to eq('https://workshop.example')
  end

  it 'has the dashboards read the inbox list again' do
    stub_domain
    account.update_cache_key('inbox')

    travel(1.minute) { expect { read }.to(change { account.cache_keys[:inbox] }) }
  end

  it 'reads through a connection made with the merchant\'s own app as well' do
    connection.destroy!
    create(:inclamo_shopify_connection, account: account, shop_domain: store)
    stub_domain

    expect(read.outcome).to eq('changed')
  end

  describe 'a store that cannot be read keeps its address, with the reason' do
    it 'when the connection is broken, without asking the store' do
      asked = stub_domain
      connection.update!(status: 'broken')

      expect_unread('connection_broken')
      expect(asked).not_to have_been_requested
    end

    it 'when there is no connection' do
      connection.destroy!

      expect_unread('not_connected')
    end

    it 'when the store app gives no key' do
      stub_store_key({ status: 503, body: { error: 'store_unavailable' } })
      connection.update!(token_expires_at: 1.minute.ago)

      expect_unread('store_data_unavailable')
    end

    it 'when the store does not answer in time' do
      stub_request(:post, shopify_graphql_url(store)).to_timeout

      expect_unread('timeout')
    end

    it 'when the store answers with an error' do
      stub_domain(status: 500, data: {})

      expect_unread('unavailable')
    end

    it 'when the store names no domain, or one that is no address' do
      [nil, '', 'maple oak.example'].each do |host|
        stub_domain(host: host)
        expect_unread('no_domain')
      end
    end

    it 'when the answer is about another store' do
      stub_domain(domain: 'another-store.myshopify.com')

      expect_unread('other_store')
    end

    it 'when the account is not active or has no storefront inbox, without asking the store' do
      asked = stub_domain
      account.update!(status: :suspended)
      expect_unread('account_not_active')
      account.update!(status: :active)
      row.update!(state: 'suspended')
      expect_unread('account_not_active')
      row.update!(state: 'active', storefront_inbox: nil)
      expect_unread('no_storefront_chat')

      expect(asked).not_to have_been_requested
    end
  end

  # The store is asked without holding its row.
  it 'names nothing for a store that was erased while it was asked' do
    answer = { data: { shop: { myshopifyDomain: store, primaryDomain: { host: 'maple.example' } } } }
    stub_request(:post, shopify_graphql_url(store)).to_return do
      Inclamo::ProvisionedAccount.find(row.id).update!(state: 'erasing', account: nil, storefront_inbox: nil)
      { status: 200, headers: { 'Content-Type' => 'application/json' }, body: answer.to_json }
    end

    expect(read).to have_attributes(outcome: 'unread', reason: 'account_not_active')
    expect(row.reload.storefront_url).to be_nil
    expect(channel.reload.website_url).to eq("https://#{store}")
  end
end
