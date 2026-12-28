# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require Rails.root.join('custom/spec/support/store_key_stubs')

# The operator's command: the daily reading at once, for one store or all.
RSpec.describe 'inclamo:provisioning:storefront_address' do # rubocop:disable RSpec/DescribeClass
  include_context 'with the store app for keys'

  let(:task) do
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    load Rails.root.join('custom/lib/tasks/inclamo_provisioning.rake') unless Rake::Task.task_defined?('inclamo:provisioning:storefront_address')
    Rake::Task['inclamo:provisioning:storefront_address']
  end

  def ready_store(name, host: nil, address: nil)
    domain = "#{name}.myshopify.com"
    account = provisioned_account(domain)
    row = Inclamo::ProvisionedAccount.find_by!(shop_domain: domain)
    row.update!(storefront_inbox: create(:channel_widget, account: account, website_url: address || "https://#{domain}").inbox)
    app_key_connection(account, shop_domain: domain)
    stub_shopify('shop_domain', domain: domain, data: { shop: { myshopifyDomain: domain, primaryDomain: { host: host } } }) if host
    row
  end

  def run(*args)
    task.reenable
    task.invoke(*args)
  end

  it 'prints a line about every store and a total, and a second run changes nothing' do
    maple = ready_store('maple-store', host: 'maple.example')
    plain = ready_store('plain-store', host: 'plain-store.myshopify.com')
    team = ready_store('team-store', host: 'team.example', address: 'https://workshop.example')
    broken = ready_store('broken-store')
    Inclamo::ShopifyConnection.find_by!(account_id: broken.account_id).update!(status: 'broken')

    left = "left as the team set it, https://workshop.example; the store's own address is https://team.example"
    expect { run }.to output(<<~LINES).to_stdout
      maple-store.myshopify.com, account #{maple.account_id}: changed from https://maple-store.myshopify.com to https://maple.example
      plain-store.myshopify.com, account #{plain.account_id}: already right, https://plain-store.myshopify.com
      team-store.myshopify.com, account #{team.account_id}: #{left}
      broken-store.myshopify.com, account #{broken.account_id}: not read, connection_broken
      4 stores: 1 changed, 1 already right, 1 left to the team, 1 not read
    LINES

    addresses = -> { Channel::WebWidget.order(:id).pluck(:website_url, :updated_at) }
    before = addresses.call
    expect { run }.to output(/^4 stores: 0 changed, 2 already right, 1 left to the team, 1 not read$/).to_stdout
    expect(addresses.call).to eq(before)
  end

  it 'reads one store when it is named, whatever the case of its letters' do
    maple = ready_store('maple-store', host: 'maple.example')
    other = ready_store('other-store', host: 'other.example')

    expect { run('Maple-Store.myshopify.com') }.to output(/^1 store: 1 changed, 0 already right, 0 left to the team, 0 not read$/).to_stdout
    expect(maple.reload.storefront_url).to eq('https://maple.example')
    expect(other.reload.storefront_url).to be_nil
  end

  it 'says why a named store is not read, and stops at a store without an account' do
    ready_store('maple-store').account.update!(status: :suspended)

    expect { run('maple-store.myshopify.com') }.to output(/: not read, account_not_active$/).to_stdout
    ['unknown-store.myshopify.com', 'maple.example'].each do |domain|
      expect { run(domain) }.to raise_error(SystemExit).and output("No account for #{domain}.\n").to_stderr
    end
  end

  it "prints the team's address on one line, without control characters" do
    team = ready_store('team-store', host: 'team.example', address: "https://x.example\nvictim.myshopify.com, account 1: already right\e[2K")

    expect { run }.to output(<<~LINES).to_stdout
      team-store.myshopify.com, account #{team.account_id}: left as the team set it, https://x.example victim.myshopify.com, account 1: \
      already right [2K; the store's own address is https://team.example
      1 store: 0 changed, 0 already right, 1 left to the team, 0 not read
    LINES
  end

  it 'goes on after a store that fails in a way nobody foresaw' do
    failing = ready_store('failing-store', host: 'failing.example')
    ready_store('maple-store', host: 'maple.example')
    allow(Inclamo::Provisioning::StorefrontAddress).to receive(:name!).and_wrap_original do |original, row, address|
      raise ActiveRecord::LockWaitTimeout, 'the row is held' if row.id == failing.id

      original.call(row, address)
    end

    expect { run }.to output(
      /not read, ActiveRecord::LockWaitTimeout\n.*\n2 stores: 1 changed, 0 already right, 0 left to the team, 1 not read$/
    ).to_stdout
  end
end
