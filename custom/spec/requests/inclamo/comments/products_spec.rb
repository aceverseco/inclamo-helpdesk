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
  let(:agent) { create(:user, account: account, role: :agent, name: 'Alex Example') }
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
    it 'is what a person confirmed, read from the store, and can be changed and taken off' do
      stub_shopify(:product_by_id, data: { product: node })

      answer = call(:put, "posts/#{commented_post.id}/product", product_id: lamp, title: 'Another title')

      expect(answer).to include('id' => commented_post.id, 'counts' => include('waiting' => 1))
      expect(answer['product']).to include('id' => lamp, 'title' => 'Desk lamp', 'url' => 'https://shop.example.com/products/desk-lamp',
                                           'image_url' => 'https://images.example.com/lamp.jpg', 'confirmed_by' => { 'id' => agent.id, 'name' => 'Alex Example' })
      expect(call(:get, "conversations/#{comment.thread.conversation.display_id}/card")['post']['product']).to eq(answer['product'])

      stub_shopify(:product_by_id, data: { product: node.merge(id: 'gid://shopify/Product/2', title: 'Floor lamp') })
      expect(call(:put, "posts/#{commented_post.id}/product", product_id: 'gid://shopify/Product/2')['product']).to include('title' => 'Floor lamp')

      expect(call(:delete, "posts/#{commented_post.id}/product")).to include('product' => nil)
      expect(commented_post.reload).to have_attributes(product_id: nil, product_confirmed_by_id: nil)
    end

    it 'stays when the store has no such product or cannot be asked' do
      commented_post.confirm_product!({ id: lamp, title: 'Desk lamp' }, user: agent)
      stub_shopify(:product_by_id, data: { product: nil })

      expect(call(:put, "posts/#{commented_post.id}/product", product_id: 'gid://shopify/Product/9'))
        .to include('error' => 'product_not_found', 'message' => a_string_including('no such product'))
      expect(response).to have_http_status(:unprocessable_entity)

      Inclamo::ShopifyConnection.delete_all
      expect(call(:put, "posts/#{commented_post.id}/product", product_id: lamp)).to include('error' => 'not_connected')
      expect(response).to have_http_status(:conflict)
      expect(call(:get, 'products', query: 'lamp')).to include('error' => 'not_connected')
      expect(commented_post.reload.product_title).to eq('Desk lamp')
    end

    it 'is not changed by a member of other inboxes' do
      call(:put, "posts/#{commented_post.id}/product", user: stranger, product_id: lamp)
      expect(response).to have_http_status(:not_found)
      call(:delete, "posts/#{commented_post.id}/product", user: stranger)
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
