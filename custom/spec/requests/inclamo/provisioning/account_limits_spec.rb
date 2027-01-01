# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/site_pages')

# The requests about one account of a website have a count of their own
# (docs/app-provisioning-setup.md), apart from every other account's and from the
# stores'.
RSpec.describe 'App provisioning: the limit of a website\'s account', type: :request do
  include_context 'with app provisioning'
  include SitePages

  # As in the provisioning limits' spec: Rack::Attack on, counting in memory,
  # for an address outside the allow-list.
  let(:outside) { { 'REMOTE_ADDR' => '203.0.113.9' } }
  let(:account) { account_with_site }

  around do |example|
    enabled = Rack::Attack.enabled
    store = Rack::Attack.cache.store
    Rack::Attack.enabled = true
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
    example.run
  ensure
    Rack::Attack.cache.store = store
    Rack::Attack.enabled = enabled
  end

  def statuses_of(requests, account, **)
    Array.new(requests) { hand_over(account, {}, headers: outside, **).status }
  end

  it 'is 30 in an hour, which the operator may change' do
    with_modified_env(INCLAMO_APP_PROVISIONING_ACCOUNT_LIMIT: nil) { expect(Inclamo::Provisioning.limit(:account)).to eq(30) }
    with_modified_env(INCLAMO_APP_PROVISIONING_ACCOUNT_LIMIT: '7') { expect(Inclamo::Provisioning.limit(:account)).to eq(7) }
    expect(Rack::Attack.throttles.fetch('inclamo/provisioning/account').period).to eq(3600)
  end

  it 'holds back one account alone, with the time to try again and nothing taken' do
    with_modified_env(INCLAMO_APP_PROVISIONING_ACCOUNT_LIMIT: '2') do
      expect(statuses_of(2, account)).to eq([422, 422])

      hand_over(account, answer(account, [page('/a')]), headers: outside)

      expect(response).to have_http_status(:too_many_requests)
      expect(response.parsed_body).to eq('error' => 'rate_limited')
      expect(response.headers['Retry-After'].to_i).to be_between(1, 3600)
      expect(account.articles.count).to eq(0)
      expect(Inclamo::ProvisioningEvent.order(:id).last).to have_attributes(outcome: 'limited', account_id: account.id, shop_domain: nil)

      another = account_with_site(website_url: 'https://other.example')
      hand_over(another, answer(another, [page('/a')], site_url: 'https://other.example'), headers: outside)
      expect(response).to have_http_status(:ok)
    end
  end

  it 'takes nothing of what the stores may ask, and the stores nothing of it' do
    with_modified_env(INCLAMO_APP_PROVISIONING_PUT_LIMIT: nil) do
      # More than the whole installation's `PUT`s about stores.
      121.times { |number| hand_over(number + 1_000_000, {}, headers: outside) }
      expect(response).to have_http_status(:unprocessable_entity)
      provision(headers: outside)
      expect(response).to have_http_status(:created)
    end

    with_modified_env(INCLAMO_APP_PROVISIONING_PUT_LIMIT: '1') do
      provision('another-store.myshopify.com', headers: outside)
      expect(response).to have_http_status(:too_many_requests)
      expect(statuses_of(1, account)).to eq([422])
    end
  end

  it 'counts only what the store app signed' do
    with_modified_env(INCLAMO_APP_PROVISIONING_ACCOUNT_LIMIT: '1') do
      expect(statuses_of(3, account, secret: 'another-secret-0123456789abcdef-0123456789abcdef')).to eq([401] * 3)
      expect(statuses_of(1, account)).to eq([422])
    end
  end
end
