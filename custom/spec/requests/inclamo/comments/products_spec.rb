# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')
require Rails.root.join('custom/spec/support/shopify_stubs')

# The product of a post, and the draft of a private message with one (capability
# social-comments). The store is stubbed and every product is made up.
RSpec.describe 'The products of the Comments section' do
  include MetaCommentsStubs

  let(:comment) { create(:inclamo_comment) }
  let(:commented_post) { comment.post }
  let(:account) { comment.account }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:stranger) { create(:user, account: account, role: :agent) }
  let(:root) { "/api/v1/accounts/#{account.id}/inclamo/comments" }
  let(:lamp) { 'gid://shopify/Product/1' }
  let(:node) do
    { id: lamp, title: 'Desk lamp', status: 'ACTIVE', onlineStoreUrl: 'https://shop.example.com/products/desk-lamp',
      featuredMedia: { preview: { image: { url: 'https://images.example.com/lamp.jpg' } } },
      variants: { pageInfo: { hasNextPage: false },
                  nodes: [{ id: 'gid://shopify/ProductVariant/1', title: 'Default Title', sku: 'LAMP', price: '49.00', availableForSale: true }] } }
  end

  around { |example| with_comments_on { example.run } }

  before do
    create(:inbox_member, inbox: comment.thread.conversation.inbox, user: agent)
    create(:inclamo_shopify_connection, account: account, shop_currency: 'GBP')
  end

  def call(verb, path, user: agent, **params)
    public_send(verb, "#{root}/#{path}", params: params, headers: user.create_new_auth_token, as: (:json unless verb == :get))
    response.parsed_body
  end

  it 'are found in the catalogue as in every product dialog' do
    stub_shopify_fixture(:product_search, 'product_search_results')

    products = call(:get, 'products', query: 'Snow')['products']

    expect(products.size).to eq(10)
    expect(products.first).to include('title' => 'The Multi-managed Snowboard', 'variants' => include(include('available_for_sale' => true)))
    expect(call(:get, 'products', query: ' ')).to eq('products' => [], 'page' => { 'has_more' => false, 'cursor' => nil })
  end

  it 'are searched only by a member of a comments inbox' do
    call(:get, 'products', query: 'Snow', user: stranger)

    expect(response).to have_http_status(:not_found)
  end

  describe 'the product of a post' do
    let(:floor_lamp) { 'gid://shopify/Product/2' }
    let(:place) { { source_id: commented_post.comment_account.external_id } }

    def stub_store(id: lamp, title: 'Desk lamp', status: 'ACTIVE')
      found = { id: id, title: title, status: status, isGiftCard: false, onlineStoreUrl: 'https://shop.example.com/products/desk-lamp', featuredMedia: nil }
      stub_shopify(:products_by_ids, data: { nodes: [found] })
    end

    def choose(product_id, revision:, **)
      call(:put, "posts/#{commented_post.id}/product", product_id: product_id, revision: revision, **)
    end

    it 'is what a person confirmed, as the store has it, and can be changed and taken off' do
      stub_store
      answer = choose(lamp, revision: 0, title: 'Another title')

      expect(answer).to include('id' => commented_post.id, 'counts' => include('waiting' => 1))
      expect(answer['binding']).to include('revision' => 1, 'url' => nil, 'updated_by' => { 'id' => agent.id, 'name' => agent.available_name },
                                           'product' => include('id' => lamp, 'title' => 'Desk lamp', 'state' => 'active'))
      expect(call(:get, "conversations/#{comment.thread.conversation.display_id}/card")['post']['binding']).to eq(answer['binding'])

      stub_store(id: floor_lamp, title: 'Floor lamp')
      expect(choose(floor_lamp, revision: 1)['binding']).to include('revision' => 2, 'product' => include('title' => 'Floor lamp'))

      expect(call(:delete, "posts/#{commented_post.id}/product", revision: 2)['binding']).to include('revision' => 3, 'product' => nil)
    end

    it 'is the one of the page of published posts, for the same publication' do
      stub_store
      choose(lamp, revision: 0)

      expect(Inclamo::MetaPostBinding.sole).to have_attributes(network: 'facebook', publication_id: commented_post.external_id, product_gid: lamp, **place)

      Inclamo::MetaPostBinding.sole.update!(product_gid: nil, url: 'https://shop.example.com/sale', revision: 2)
      expect(call(:get, "posts/#{commented_post.id}")['binding']).to include('product' => nil, 'url' => 'https://shop.example.com/sale', 'revision' => 2)
    end

    it 'is not written over a choice somebody made since' do
      bind_publication(account, commented_post.external_id, **place, url: 'https://shop.example.com/sale')
      stub_store

      expect(choose(lamp, revision: 0)).to include('error' => 'binding_conflict', 'binding' => include('revision' => 1, 'url' => 'https://shop.example.com/sale'))
      expect(response).to have_http_status(:conflict)
      call(:delete, "posts/#{commented_post.id}/product", revision: 0)
      expect(response).to have_http_status(:conflict)
      expect(choose(lamp, revision: nil)).to include('error' => 'invalid_revision')
      expect(commented_post.reload.product_id).to be_nil
    end

    it 'stays when the store does not have the product, does not sell it or cannot be asked' do
      bind_publication(account, commented_post.external_id, **place, product_gid: lamp)
      stub_shopify(:products_by_ids, data: { nodes: [nil] })
      expect(choose(floor_lamp, revision: 1)).to include('error' => 'product_not_found', 'message' => be_present)
      expect(response).to have_http_status(:unprocessable_entity)
      stub_store(id: floor_lamp, status: 'DRAFT')
      expect(choose(floor_lamp, revision: 1)['error']).to eq('product_unavailable')
      expect(choose('2', revision: 1)['error']).to eq('invalid_product')

      Inclamo::ShopifyConnection.delete_all
      expect(choose(floor_lamp, revision: 1)).to eq('error' => 'not_connected')
      expect(call(:get, 'products', query: 'lamp')).to eq('error' => 'not_connected')
      expect(commented_post.reload.product_id).to eq(lamp)
    end

    it 'is not changed by a member of other inboxes' do
      choose(lamp, revision: 0, user: stranger)
      expect(response).to have_http_status(:not_found)
      call(:delete, "posts/#{commented_post.id}/product", user: stranger, revision: 0)
      expect(response).to have_http_status(:not_found)
      expect(WebMock).not_to have_requested(:any, /myshopify/)
    end
  end

  describe 'the draft of a private message' do
    let(:schema) { YAML.load_file(Rails.root.join('custom/swagger/inclamo.yml')).dig('components', 'schemas', 'CommentMessageDraft') }

    def draft(**params)
      call(:get, "items/#{comment.id}/private_message/draft", **params)
    end

    it 'has the title, the price of this moment and the address, and stores nothing' do
      stub_shopify(:product_by_id, data: { product: node })

      answer = draft(product_id: lamp)

      expect(answer.keys).to match_array(schema['required'])
      expect(answer).to include('text' => 'Hello! Here is the product you asked about: Desk lamp, £49.00.', 'link' => 'https://shop.example.com/products/desk-lamp',
                                'text_unit' => 'characters')
      expect(answer['text_limit']).to be_between(1_700, 1_950)
      expect(answer['product']).to eq('id' => lamp, 'title' => 'Desk lamp', 'image_url' => 'https://images.example.com/lamp.jpg', 'available_for_sale' => true,
                                      'price' => { 'amount' => '49.00', 'currency' => 'GBP', 'from' => false })
      expect(Inclamo::CommentAction.count).to eq(0)
    end

    it 'says why there is none' do
      expect(draft).to include('error' => 'product_not_found')
      stub_shopify(:product_by_id, status: 503, data: {})
      expect(draft(product_id: lamp)).to include('error' => 'store_unavailable', 'message' => a_string_including('did not answer'))
      expect(response).to have_http_status(:bad_gateway)

      draft(product_id: lamp, user: stranger)
      expect(response).to have_http_status(:not_found)
    end
  end
end
