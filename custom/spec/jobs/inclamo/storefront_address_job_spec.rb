# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/store_key_stubs')

# The daily reading of every store's domain: which stores it asks for, one job
# each, and what it leaves in the log.
RSpec.describe Inclamo::StorefrontAddressJob do
  include_context 'with the store app for keys'

  # A store of the app with a storefront inbox at its Shopify address and a
  # connection through the app.
  def ready_store(name, state: 'active', connected: true, inbox: true)
    domain = "#{name}.myshopify.com"
    account = provisioned_account(domain, state: state)
    row = Inclamo::ProvisionedAccount.find_by!(shop_domain: domain)
    row.update!(storefront_inbox: create(:channel_widget, account: account, website_url: "https://#{domain}").inbox) if inbox
    app_key_connection(account, shop_domain: domain) if connected
    row
  end

  def stub_domain(row, host)
    stub_shopify('shop_domain', domain: row.shop_domain, data: { shop: { myshopifyDomain: row.shop_domain, primaryDomain: { host: host } } })
  end

  def address_of(row)
    row.reload.storefront_inbox.channel.website_url
  end

  it 'starts one job per store on the queue of the schedule, spread over an hour' do
    rows = %w[first-store second-store third-store].map { |name| ready_store(name) }

    freeze_time do
      expect { described_class.perform_now }
        .to have_enqueued_job(described_class).exactly(3).times.on_queue('scheduled_jobs')
      started = enqueued_jobs.select { |job| job['job_class'] == described_class.name }
      expect(started.map { |job| job['arguments'] }).to eq(rows.map { |row| [row.id] })
      expect(started.map { |job| (Time.zone.at(job[:at]) - Time.current).round }).to eq([0, 1200, 2400])
    end
  end

  it 'asks for no store that is suspended, being erased or erased, and none without a storefront inbox or a working connection' do
    ready_store('suspended-store', state: 'suspended')
    ready_store('hand-suspended').account.update!(status: :suspended)
    %w[erasing erased].each { |state| Inclamo::ProvisionedAccount.create!(shop_domain: "#{state}-store.myshopify.com", state: state) }
    ready_store('unconnected-store', connected: false)
    Inclamo::ShopifyConnection.find_by!(account_id: ready_store('broken-store').account_id).update!(status: 'broken')
    ready_store('no-chat-store', inbox: false)

    expect { described_class.perform_now }.not_to have_enqueued_job(described_class)
  end

  it 'gives each store its domain, whatever comes of the others' do
    silent = ready_store('silent-store')
    maple = ready_store('maple-store')
    stub_request(:post, shopify_graphql_url(silent.shop_domain)).to_timeout
    stub_domain(maple, 'maple.example')

    perform_enqueued_jobs(only: described_class) { described_class.perform_later }

    expect(address_of(silent)).to eq('https://silent-store.myshopify.com')
    expect(address_of(maple)).to eq('https://maple.example')
  end

  it 'logs one line per store: the account and what came of it' do
    maple = ready_store('maple-store')
    silent = ready_store('silent-store')
    stub_domain(maple, 'maple.example')
    stub_request(:post, shopify_graphql_url(silent.shop_domain)).to_timeout
    allow(Rails.logger).to receive(:info)

    [maple, silent].each { |row| described_class.perform_now(row.id) }

    expect(Rails.logger).to have_received(:info).with("[inclamo storefront address] account #{maple.account_id}: changed").once
    expect(Rails.logger).to have_received(:info).with("[inclamo storefront address] account #{silent.account_id}: unread timeout").once
  end

  it 'does nothing for a store that is gone' do
    expect { described_class.perform_now(0) }.not_to raise_error
    erased = Inclamo::ProvisionedAccount.create!(shop_domain: 'erased-store.myshopify.com', state: 'erased')
    expect(described_class.perform_now(erased.id)).to be_nil
  end
end
