# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_stubs')
require Rails.root.join('custom/spec/support/shopify_stubs')

RSpec.describe 'Inclamo product search for a publication API', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:url) { "/api/v1/accounts/#{account.id}/inclamo/meta/products" }
  let(:page) { "facebook:#{MetaStubs::PAGE_ID}" }
  let!(:connection) { create(:inclamo_shopify_connection, account: account, shop_currency: 'UAH') }

  before { create_page_inbox(account, members: [agent]) }

  def search(query, as: agent, source: page, after: nil)
    get url, params: { source: source, query: query, after: after }.compact, headers: as.create_new_auth_token
    response.parsed_body
  end

  def search_requests(&block)
    a_request(:post, shopify_graphql_url).with { |request| block.call(JSON.parse(request.body)['variables']) }
  end

  it 'finds products by title before anyone has written about the publication' do
    stub_shopify_fixture(:product_search, 'product_search_results')

    found = search('Snow')

    expect(response).to have_http_status(:ok)
    expect(Conversation.count).to eq(0)
    expect(found['products'].first).to include('title' => 'The Multi-managed Snowboard')
    expect(found['products'].first['variants'].first).to include('sku' => 'sku-managed-1', 'price' => { 'amount' => '629.95', 'currency' => 'UAH' })
    expect(found['page'].keys).to match_array(%w[has_more cursor])
  end

  it 'finds products by SKU, and the next page' do
    stub_shopify_fixture(:product_search, 'product_search_results')

    search('sku-managed-1', after: 'eyJsYXN0X2lkIjoxfQ==')

    expect(search_requests { |sent| sent['query'].include?('sku:"sku-managed-1"') && sent['after'] == 'eyJsYXN0X2lkIjoxfQ==' }).to have_been_made.once
  end

  it 'answers one thing for a source that is not theirs, whatever the state of the store' do
    stranger = create(:user, account: account, role: :agent)
    create_page_inbox(create(:account), page_id: '100000000000002')
    refusal = { 'error' => 'source_not_found', 'message' => 'This Page or Instagram account is not available to you.' }

    expect(search('mug', as: stranger)).to eq(refusal)
    connection.destroy!
    expect(search('mug', as: stranger)).to eq(refusal)
    expect(search('mug', source: 'facebook:100000000000002')).to eq(refusal)
    expect(search('mug', source: nil)).to eq(refusal)
    expect(response).to have_http_status(:not_found)
    expect(a_request(:post, shopify_graphql_url)).not_to have_been_made
  end

  it 'says why the catalogue cannot be searched, as the search of a conversation does' do
    connection.update!(scopes: %w[read_customers read_orders])
    expect([search('mug'), response.status]).to eq([{ 'error' => 'missing_scope', 'missing_scopes' => ['read_products'] }, 422])

    connection.update!(status: 'broken')
    expect([search('mug'), response.status]).to eq([{ 'error' => 'connection_broken' }, 409])

    connection.destroy!
    expect([search('mug'), response.status]).to eq([{ 'error' => 'not_connected' }, 404])
    expect(a_request(:post, shopify_graphql_url)).not_to have_been_made
  end

  it 'says the store did not answer' do
    stub_request(:post, shopify_graphql_url).to_return(status: 503)

    expect(search('mug')).to include('error' => 'store_unreachable', 'reason' => 'unavailable')
    expect(response).to have_http_status(:bad_gateway)
  end
end
