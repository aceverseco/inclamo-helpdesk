# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_shop_api_stubs')

# The TikTok Shop section of a conversation and the cards the team sends
# (capability tiktok-shop-channel: "The order beside the chat comes from
# TikTok Shop and belongs to the buyer", "Products are sent as TikTok
# product cards").
RSpec.describe 'TikTok Shop section of a conversation', type: :request do
  include TiktokShopApiStubs

  around { |example| with_modified_env(TiktokShopApiStubs::TIKTOK_APP_ENV) { example.run } }

  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account, shop_name: 'Example Lamps') }
  let(:conversation) do
    Inclamo::TiktokShop::Mapping.find_or_create_conversation!(
      connection, tiktok_conversation_id: '7400000000000000001', buyer: { user_id: TiktokShopApiStubs::BUYER_ID, nickname: 'Example Buyer' }
    )
  end
  let(:base) { "/api/v1/accounts/#{account.id}/inclamo/tiktok_shop/conversations/#{conversation.display_id}" }

  before do
    create(:inbox_member, inbox: connection.inbox, user: agent)
    stub_tiktok_after_sales
  end

  def call(verb, path, params = nil)
    send(verb, "#{base}/#{path}", params: params, headers: agent.create_new_auth_token, as: :json)
    response.parsed_body
  end

  def buyer_card(type, id)
    create(:message, account: account, inbox: connection.inbox, conversation: conversation, message_type: :incoming,
                     sender: conversation.contact, content: nil, content_attributes: Inclamo::TiktokShop::Mapping.card_attributes(type, id))
  end

  describe 'the panel' do
    it "lists only this buyer's TikTok Shop orders with status, packages and their cancellation, return and refund requests" do
      stub_tiktok(:post, '/order/202309/orders/search',
                  { 'orders' => [tiktok_order, tiktok_order(id: '576000000000000009', user_id: TiktokShopApiStubs::OTHER_BUYER_ID)] })
      stub_tiktok_after_sales(cancellations: [tiktok_cancellation(status: 'CANCELLATION_REQUEST_CANCEL', create_time: 1_764_600_000)],
                              returns: [tiktok_return(type: 'REFUND', create_time: 1_764_700_000)])

      body = call(:get, 'panel')

      expect(body).to include('state' => 'ready', 'card_order' => nil)
      expect(body['connection']).to include('status' => 'connected', 'shop_name' => 'Example Lamps')
      expect(body['orders'].pluck('id')).to eq(['576000000000000001'])
      expect(body['orders'].first).to include(
        'status' => 'IN_TRANSIT', 'total' => { 'amount' => '24.90', 'currency' => 'GBP' },
        'packages' => [{ 'id' => '1152000000000000001', 'status' => 'FULFILLING', 'carrier' => 'Example Post', 'tracking_number' => 'TT000000001GB' }],
        'after_sales' => [{ 'id' => '4035100000000000001', 'type' => 'REFUND', 'status' => 'RETURN_OR_REFUND_REQUEST_PENDING' },
                          { 'id' => '4035000000000000001', 'type' => 'BUYER_CANCEL', 'status' => 'CANCELLATION_REQUEST_CANCEL' }]
      )
      expect(a_request(:post, %r{/return_refund/}).with(body: { order_ids: ['576000000000000001'] })).to have_been_made.twice
    end

    it 'still lists the orders when TikTok does not answer for their cancellations, returns and refunds' do
      stub_tiktok(:post, '/order/202309/orders/search', { 'orders' => [tiktok_order] })
      stub_tiktok(:post, '/return_refund/202602/cancellations/search', {}, status: 429, code: 36_009_002)

      body = call(:get, 'panel')

      expect(body['state']).to eq('ready')
      expect(body['orders'].sole).to include('id' => '576000000000000001', 'status' => 'IN_TRANSIT', 'after_sales' => nil)
    end

    it "shows the order of the buyer's order card with its status, packages and tracking" do
      stub_tiktok(:post, '/order/202309/orders/search', { 'orders' => [tiktok_order] })
      stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order] })
      stub_tiktok(:get, '/fulfillment/202309/orders/576000000000000001/tracking', tiktok_tracking)
      buyer_card('order', '576000000000000001')

      card_order = call(:get, 'panel')['card_order']

      expect(card_order).to include('id' => '576000000000000001', 'status' => 'IN_TRANSIT')
      expect(card_order['packages'].sole).to include('tracking_number' => 'TT000000001GB')
      expect(card_order['tracking'].pluck('description')).to eq(['Parcel at the local depot', 'Parcel collected by the carrier'])
    end

    it 'does not show an order of another buyer, typed or carded' do
      stub_tiktok(:post, '/order/202309/orders/search', { 'orders' => [] })
      stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order(user_id: TiktokShopApiStubs::OTHER_BUYER_ID)] })
      buyer_card('order', '576000000000000001')

      expect(call(:get, 'panel')['card_order']).to be_nil

      body = call(:get, 'orders/576000000000000001')
      expect(response).to have_http_status(:not_found)
      expect(body).to eq('error' => 'order_not_found', 'message' => I18n.t('inclamo.tiktok_shop.errors.order_not_found'))
      expect(a_request(:get, %r{/tracking})).not_to have_been_made
    end

    it "opens one of the buyer's orders with its tracking" do
      stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order] })
      stub_tiktok(:get, '/fulfillment/202309/orders/576000000000000001/tracking', tiktok_tracking)

      body = call(:get, 'orders/576000000000000001')

      expect(response).to have_http_status(:ok)
      expect(body['order']).to include('id' => '576000000000000001', 'tracking' => be_an(Array))
    end

    it 'says that TikTok refused to answer, never that there is no such order' do
      stub_tiktok(:post, '/order/202309/orders/search', {}, code: 36_009_001)
      stub_tiktok(:get, '/order/202507/orders', {}, code: 36_009_001)

      expect(call(:get, 'panel')).to include('state' => 'unavailable', 'reason' => 'refused', 'orders' => [])
      expect(call(:get, 'orders/576000000000000001'))
        .to eq('error' => 'tiktok_unavailable', 'reason' => 'refused', 'message' => I18n.t('inclamo.tiktok_shop.errors.tiktok_unavailable'))
      expect(response).to have_http_status(:bad_gateway)
    end

    it "still lists the buyer's orders when TikTok refuses the order of a card alone" do
      stub_tiktok(:post, '/order/202309/orders/search', { 'orders' => [tiktok_order] })
      stub_tiktok(:get, '/order/202507/orders', {}, code: 36_009_001)
      buyer_card('order', '576000000000000002')

      expect(call(:get, 'panel')).to include('state' => 'ready', 'card_order' => nil, 'orders' => have_attributes(size: 1))
    end

    it 'says when TikTok did not answer, and asks nothing for a shop that is no longer connected' do
      stub_tiktok(:post, '/order/202309/orders/search', {}, status: 503, code: 36_009_003)
      expect(call(:get, 'panel')).to include('state' => 'unavailable', 'reason' => 'unavailable', 'orders' => [])

      connection.revoke!
      WebMock.reset!
      expect(call(:get, 'panel')).to include('state' => 'not_connected', 'connection' => include('status' => 'revoked'))
      expect(call(:get, 'orders/576000000000000001')).to include('error' => 'not_connected', 'status' => 'revoked')
      expect(response).to have_http_status(:conflict)
      expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made
    end

    it 'reads no store order or customer for the conversation and offers no store action' do
      create(:inclamo_shopify_connection, account: account)
      Inclamo::Shopify::CustomerMatcher.remember!(conversation.contact, 'gid://shopify/Customer/1')

      get "/api/v1/accounts/#{account.id}/inclamo/shopify/conversations/#{conversation.display_id}/panel", headers: agent.create_new_auth_token
      expect(response.parsed_body).to include('state' => 'tiktok_shop')
      expect(response.parsed_body).not_to have_key('orders')

      post "/api/v1/accounts/#{account.id}/inclamo/shopify/conversations/#{conversation.display_id}/customer",
           params: { customer_id: 'gid://shopify/Customer/1' }, headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body).to eq('error' => 'tiktok_shop_conversation')

      reader = instance_double(Inclamo::Shopify::OrderReader)
      match = Inclamo::Shopify::CustomerMatcher.new(reader, conversation.contact, limited: false).call
      expect(match.state).to eq('no_identifier')
      expect(a_request(:any, /myshopify/)).not_to have_been_made
    end
  end

  describe 'a member without access to the inbox' do
    let(:outsider) { create(:user, account: account, role: :agent) }
    let(:calls) do
      [[:get, "#{base}/panel"], [:get, "#{base}/orders/576000000000000001"], [:get, "#{base}/products?query=lamp"], [:post, "#{base}/cards"]]
    end

    # Each call gets headers of its own: a JSON GET of a spec leaves its method in them.
    def answers_to(headers)
      calls.map do |verb, path|
        send(verb, path, params: { type: 'order', order_id: '576000000000000001' }, headers: headers.dup, as: :json)
        response.status
      end
    end

    it 'reads nothing and sends nothing' do
      expect(answers_to(outsider.create_new_auth_token)).to all(eq(401))
      expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made
      expect(conversation.messages.outgoing).to be_empty
    end

    it "is refused with another account's credentials too" do
      expect(answers_to(create(:user, account: create(:account), role: :administrator).create_new_auth_token)).to all(eq(401))
      expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made
    end
  end

  describe 'the products' do
    it "offers only the shop's live products, with TikTok's price and stock" do
      create(:inclamo_tiktok_shop_product, connection: connection, product_id: '1729000000000000001', sku_id: '1729100000000000001', title: 'Desk lamp')
      create(:inclamo_tiktok_shop_product, connection: connection, product_id: '1729000000000000002', sku_id: '1729100000000000002',
                                             title: 'Desk lamp (old)', status: 'SELLER_DEACTIVATED')

      body = call(:get, 'products', { query: 'lamp' })

      expect(body['products']).to eq([{ 'product_id' => '1729000000000000001', 'sku_id' => '1729100000000000001', 'title' => 'Desk lamp',
                                        'price' => { 'amount' => '24.90', 'currency' => 'GBP' }, 'stock' => 12, 'status' => 'ACTIVATE' }])
    end
  end

  describe 'a card the team sends' do
    it 'posts a product card as the member, never a link, after TikTok says the product is live' do
      stub_tiktok(:get, '/product/202309/products/1729000000000000001', tiktok_product)

      body = call(:post, 'cards', { type: 'product', product_id: '1729000000000000001' })

      expect(response).to have_http_status(:created)
      message = conversation.messages.find(body['id'])
      expect(message).to have_attributes(message_type: 'outgoing', sender: agent, private: false, content: 'Product card: Desk lamp')
      expect(Inclamo::TiktokShop::Mapping.card(message.reload)).to eq('type' => 'product', 'id' => '1729000000000000001')
      expect(message.content).not_to match(%r{https?://})
    end

    it "posts an order card for one of the buyer's orders" do
      stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order] })

      body = call(:post, 'cards', { type: 'order', order_id: '576000000000000001' })

      expect(response).to have_http_status(:created)
      expect(Inclamo::TiktokShop::Mapping.card(Message.find(body['id']))).to eq('type' => 'order', 'id' => '576000000000000001')
    end

    it 'sends no card when TikTok refuses to answer, and does not say that the order or the product is not there' do
      stub_tiktok(:get, '/order/202507/orders', {}, code: 36_009_001)
      stub_tiktok(:get, '/product/202309/products/1729000000000000001', {}, code: 36_009_001)

      [{ type: 'order', order_id: '576000000000000001' }, { type: 'product', product_id: '1729000000000000001' }].each do |card|
        expect(call(:post, 'cards', card)).to include('error' => 'tiktok_unavailable', 'reason' => 'refused')
        expect(response).to have_http_status(:bad_gateway)
      end
      expect(conversation.messages.outgoing).to be_empty
    end

    it "sends no card for a product that is not live, another buyer's order or nothing named" do
      stub_tiktok(:get, '/product/202309/products/1729000000000000001', tiktok_product(status: 'PLATFORM_DEACTIVATED'))
      stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order(user_id: TiktokShopApiStubs::OTHER_BUYER_ID)] })

      expect(call(:post, 'cards', { type: 'product', product_id: '1729000000000000001' })).to include('error' => 'product_not_live')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(call(:post, 'cards', { type: 'order', order_id: '576000000000000001' })).to include('error' => 'order_not_found')
      expect(response).to have_http_status(:not_found)
      call(:post, 'cards', { type: 'link', product_id: '1729000000000000001' })
      expect(response).to have_http_status(:unprocessable_entity)
      expect(conversation.messages.outgoing).to be_empty
    end
  end
end
