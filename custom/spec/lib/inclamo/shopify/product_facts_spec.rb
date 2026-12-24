# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/shopify_stubs')

RSpec.describe Inclamo::Shopify::ProductFacts do
  let(:account) { create(:account) }
  let!(:connection) { create(:inclamo_shopify_connection, account: account) }
  let(:ids) { (501..504).map { |id| "gid://shopify/Product/#{id}" } }

  def facts(**options)
    described_class.new(Inclamo::Shopify::Catalogue.new(account.id), **options)
  end

  def asked
    a_request(:post, shopify_graphql_url)
  end

  it 'tells a product that can be offered from one that cannot and one the store does not know' do
    stub_shopify_fixture(:products_by_ids, 'products_by_ids')

    found = facts.fetch(ids)

    expect(found.values.pluck(:title)).to eq(['Winter boot', 'Summer sandal', 'Gift card', nil])
    expect(found.values.pluck(:state)).to eq(%w[active inactive inactive missing])
  end

  it 'asks the store once a minute for the same products, and at once when asked to' do
    stub_shopify_fixture(:products_by_ids, 'products_by_ids')
    first = facts.fetch(ids)

    expect(facts.fetch(ids)).to eq(first)
    expect(asked).to have_been_made.once

    facts(fresh: true).fetch(ids)
    expect(asked).to have_been_made.twice
  end

  it 'does not mistake the products of a store connected before for those of this one' do
    stub_shopify_fixture(:products_by_ids, 'products_by_ids')
    facts.fetch(ids)
    connection.update!(shop_domain: 'other-store.myshopify.com')
    stub_shopify(:products_by_ids, data: { nodes: [nil] * 4 }, domain: 'other-store.myshopify.com')

    expect(facts.fetch(ids).values.pluck(:state).uniq).to eq(['missing'])
  end

  it 'knows nothing of the products when the store cannot be asked, and does not try it' do
    connection.update!(scopes: %w[read_orders])
    expect(facts.fetch(ids).values.pluck(:state).uniq).to eq(['unknown'])

    connection.destroy!
    expect(facts.fetch(ids).values.pluck(:state).uniq).to eq(['unknown'])
    expect(asked).not_to have_been_made
  end

  it 'tries a store that does not answer once' do
    stub_request(:post, shopify_graphql_url).to_timeout
    one = facts

    expect(one.fetch(ids).values.pluck(:state).uniq).to eq(['unknown'])
    one.fetch(ids)
    expect(asked).to have_been_made.once
  end

  it 'asks the store itself about a product about to be chosen, and says when it did not answer' do
    stub_shopify_fixture(:products_by_ids, 'products_by_ids')
    facts.fetch(ids)

    expect(facts.ask(ids.first)).to include(title: 'Winter boot', state: 'active')
    expect(asked).to have_been_made.twice

    stub_request(:post, shopify_graphql_url).to_return(status: 503)
    expect { facts.ask(ids.first) }.to raise_error(Inclamo::Shopify::Error::Unavailable)
  end

  it 'does not show what it remembers once the store app gives no key to the store' do
    stub_shopify_fixture(:products_by_ids, 'products_by_ids')
    facts.fetch(ids)
    connection.update_columns(auth_kind: 'app_key', access_token: nil, token_expires_at: nil) # rubocop:disable Rails/SkipsModelValidations

    expect(facts.fetch(ids).values.pluck(:state).uniq).to eq(['unknown'])
  end
end
