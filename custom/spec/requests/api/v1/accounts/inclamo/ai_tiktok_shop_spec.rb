# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/tiktok_shop_api_stubs')

# The AI agent's TikTok Shop calls (docs/ai-connector.md §5.5).
RSpec.describe 'Inclamo AI agent TikTok Shop calls', type: :request do
  include AiServiceStubs
  include TiktokShopApiStubs

  around { |example| with_modified_env(TiktokShopApiStubs::TIKTOK_APP_ENV) { example.run } }

  let(:account) { create(:account) }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
  let!(:record) { connect_ai_agent(account, [connection.inbox]) }
  let(:bot) { AgentBot.find(record.agent_bot_id) }
  let(:bot_headers) { { 'api_access_token' => bot.access_token.token } }
  let(:conversation) do
    Inclamo::TiktokShop::Mapping.find_or_create_conversation!(
      connection, tiktok_conversation_id: '7400000000000000001', buyer: { user_id: TiktokShopApiStubs::BUYER_ID, nickname: 'Example Buyer' }
    ).tap { |made| made.update!(status: :pending) }
  end
  let(:base) { "/api/v1/accounts/#{account.id}/inclamo/ai/conversations/#{conversation.display_id}" }

  def call(verb, path, params = nil)
    send(verb, "#{base}/#{path}", params: params, headers: bot_headers, as: :json)
    response.parsed_body
  end

  it 'names the channel in the history' do
    expect(call(:get, 'messages')).to include('id' => conversation.display_id, 'channel' => 'tiktok_shop')
  end

  describe 'the orders' do
    before { stub_tiktok_after_sales }

    it "answers only the conversation buyer's orders, newest first, at most 10" do
      listed = (1..11).map { |n| tiktok_order(id: format('5760000000000000%02d', n)) } + [tiktok_order(id: '576000000000000099', user_id: TiktokShopApiStubs::OTHER_BUYER_ID)]
      stub_tiktok(:post, '/order/202309/orders/search', { 'orders' => listed })

      body = call(:get, 'tiktok/orders')

      expect(response).to have_http_status(:ok)
      expect(body['orders'].size).to eq(10)
      expect(body['orders'].pluck('id')).not_to include('576000000000000099')
      expect(body['orders'].first.keys).to match_array(%w[id status created_at updated_at total items packages after_sales])
      expect(body['orders'].pluck('after_sales')).to all(eq([]))
    end

    it "names an order's return and refund request, and answers the order when TikTok does not answer for its requests" do
      stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order] })
      stub_tiktok(:get, '/fulfillment/202309/orders/576000000000000001/tracking', tiktok_tracking)
      stub_tiktok_after_sales(returns: [tiktok_return(status: 'BUYER_SHIPPED_ITEM')])

      expect(call(:get, 'tiktok/orders/576000000000000001')['order']['after_sales'])
        .to eq([{ 'id' => '4035100000000000001', 'type' => 'RETURN_AND_REFUND', 'status' => 'BUYER_SHIPPED_ITEM' }])

      stub_tiktok(:post, '/return_refund/202610/returns/search', {}, code: 105_005)
      body = call(:get, 'tiktok/orders/576000000000000001')

      expect(response).to have_http_status(:ok)
      expect(body['order']).to include('status' => 'IN_TRANSIT', 'after_sales' => nil, 'tracking' => have_attributes(size: 2))
    end

    it "answers one of the buyer's orders with its tracking, and another buyer's order as one that does not exist" do
      stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order] })
      stub_tiktok(:get, '/fulfillment/202309/orders/576000000000000001/tracking', tiktok_tracking)
      expect(call(:get, 'tiktok/orders/576000000000000001')['order']).to include('status' => 'IN_TRANSIT', 'tracking' => have_attributes(size: 2))

      stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order(user_id: TiktokShopApiStubs::OTHER_BUYER_ID)] })
      other = call(:get, 'tiktok/orders/576000000000000001')
      stub_tiktok(:get, '/order/202507/orders', {}, code: 21_008_111)
      unknown = call(:get, 'tiktok/orders/576000000000000001')

      expect(response).to have_http_status(:not_found)
      expect(other).to eq(unknown)
      expect(other).to eq('error' => 'order_not_found', 'message' => I18n.t('inclamo.ai_agent.errors.order_not_found'))
    end

    # An app without the Order Information permission, for one: the agent must
    # not tell the buyer that there is no such order.
    it 'says that TikTok refused to answer, never that there is no such order' do
      stub_tiktok(:get, '/order/202507/orders', {}, code: 36_009_001)

      expect(call(:get, 'tiktok/orders/576000000000000001'))
        .to eq('error' => 'tiktok_unavailable', 'reason' => 'refused', 'message' => I18n.t('inclamo.ai_agent.errors.tiktok_unavailable'))
      expect(response).to have_http_status(:bad_gateway)
    end

    it 'says when TikTok did not answer, and when the shop is no longer connected' do
      stub_tiktok(:post, '/order/202309/orders/search', {}, status: 429, code: 36_009_002)
      expect(call(:get, 'tiktok/orders')).to include('error' => 'tiktok_unavailable', 'reason' => 'throttled')
      expect(response).to have_http_status(:bad_gateway)

      connection.revoke!(hand_over: false)
      expect(call(:get, 'tiktok/orders')).to include('error' => 'not_connected')
      expect(response).to have_http_status(:conflict)
    end

    it "refuses the store's order calls in a TikTok Shop conversation" do
      create(:inclamo_shopify_connection, account: account)

      expect(call(:get, 'orders')).to eq('error' => 'tiktok_shop_conversation')
      expect(response).to have_http_status(:conflict)
      expect(a_request(:any, /myshopify/)).not_to have_been_made
    end
  end

  describe 'who may call' do
    # The answers to every call for the conversation. Each call gets headers of
    # its own: a JSON GET of a spec leaves its method in them.
    def answers_to(headers, target = conversation)
      [[:get, 'orders'], [:get, 'orders/576000000000000001'], [:get, 'products'], [:post, 'cards']].map do |verb, path|
        send(verb, "/api/v1/accounts/#{account.id}/inclamo/ai/conversations/#{target.display_id}/tiktok/#{path}",
             params: { type: 'order', order_id: '576000000000000001' }, headers: headers.dup, as: :json)
        response.status
      end
    end

    it 'refuses the agent a TikTok Shop conversation of an inbox it was not given' do
      others = create(:inclamo_tiktok_shop_connection, :with_inbox, account: account, shop_id: '7495000000000000202', shop_name: 'Another Shop')
      elsewhere = Inclamo::TiktokShop::Mapping.find_or_create_conversation!(
        others, tiktok_conversation_id: '7400000000000000009', buyer: { user_id: '7000000000000000009', nickname: 'Another Buyer' }
      )

      expect(answers_to(bot_headers, elsewhere)).to all(eq(403))
      expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made
      expect(elsewhere.messages.outgoing).to be_empty
    end

    it "refuses another account's agent" do
      other = create(:account)
      theirs = connect_ai_agent(other, [create(:channel_widget, account: other).inbox])

      expect(answers_to('api_access_token' => AgentBot.find(theirs.agent_bot_id).access_token.token)).to all(eq(401))
      expect(answers_to({})).to all(eq(401))
      expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made
      expect(conversation.messages.outgoing).to be_empty
    end
  end

  describe 'the products' do
    it 'answers only products live on TikTok' do
      create(:inclamo_tiktok_shop_product, connection: connection, product_id: '1729000000000000001', sku_id: '1729100000000000001',
                                           title: 'Desk lamp', seller_sku: 'LAMP-BLK')
      create(:inclamo_tiktok_shop_product, connection: connection, product_id: '1729000000000000002', sku_id: '1729100000000000002',
                                           title: 'Desk lamp (old)', seller_sku: 'LAMP-OLD', status: 'SELLER_DEACTIVATED')

      expect(call(:get, 'tiktok/products', { query: 'LAMP-BLK' })['products'].pluck('product_id')).to eq(['1729000000000000001'])
      expect(call(:get, 'tiktok/products', { query: 'LAMP-OLD' })['products']).to eq([])
    end
  end

  describe 'a card' do
    it "posts a live product's card as the agent while the conversation is Pending" do
      stub_tiktok(:get, '/product/202309/products/1729000000000000001', tiktok_product)

      body = call(:post, 'tiktok/cards', { type: 'product', product_id: '1729000000000000001' })

      expect(response).to have_http_status(:created)
      message = conversation.messages.find(body['id'])
      expect(message).to have_attributes(message_type: 'outgoing', sender: bot, private: false)
      expect(Inclamo::TiktokShop::Mapping.card(message.reload)).to eq('type' => 'product', 'id' => '1729000000000000001')
      expect(conversation.reload.status).to eq('pending')
    end

    it "posts an order card only for one of the buyer's orders" do
      stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order] })
      call(:post, 'tiktok/cards', { type: 'order', order_id: '576000000000000001' })
      expect(response).to have_http_status(:created)

      stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order(user_id: TiktokShopApiStubs::OTHER_BUYER_ID)] })
      expect(call(:post, 'tiktok/cards', { type: 'order', order_id: '576000000000000001' })).to include('error' => 'order_not_found')
      expect(response).to have_http_status(:not_found)
    end

    it 'sends no card when TikTok refuses to answer, and does not say that the order or the product is not there' do
      stub_tiktok(:get, '/order/202507/orders', {}, code: 36_009_001)
      stub_tiktok(:get, '/product/202309/products/1729000000000000001', {}, code: 36_009_001)

      [{ type: 'order', order_id: '576000000000000001' }, { type: 'product', product_id: '1729000000000000001' }].each do |card|
        expect(call(:post, 'tiktok/cards', card)).to include('error' => 'tiktok_unavailable', 'reason' => 'refused')
        expect(response).to have_http_status(:bad_gateway)
      end
      expect(conversation.messages.outgoing).to be_empty
    end

    it 'sends no card for a product that is not live, or when no card is named' do
      stub_tiktok(:get, '/product/202309/products/1729000000000000001', tiktok_product(status: 'SELLER_DEACTIVATED'))

      expect(call(:post, 'tiktok/cards', { type: 'product', product_id: '1729000000000000001' })).to include('error' => 'product_not_live')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(call(:post, 'tiktok/cards', { type: 'product' })).to include('error' => 'invalid_request')
      expect(call(:post, 'tiktok/cards', {})).to include('error' => 'invalid_request')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(conversation.messages.outgoing).to be_empty
    end

    it 'posts nothing once a person has the conversation, without asking TikTok' do
      conversation.update!(status: :open)

      body = call(:post, 'tiktok/cards', { type: 'product', product_id: '1729000000000000001' })

      expect(response).to have_http_status(:conflict)
      expect(body).to include('error' => 'conversation_not_pending', 'status' => 'open')
      expect(conversation.messages.outgoing).to be_empty
      expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made
    end

    it 'posts nothing when a person takes the conversation while TikTok is asked' do
      stub_request(:get, %r{/product/202309/products/1729000000000000001\?}).to_return do
        Conversation.find(conversation.id).update!(status: :open)
        { status: 200, body: { code: 0, message: 'Success', request_id: 'r', data: tiktok_product }.to_json, headers: { 'Content-Type' => 'application/json' } }
      end

      body = call(:post, 'tiktok/cards', { type: 'product', product_id: '1729000000000000001' })

      expect(response).to have_http_status(:conflict)
      expect(body).to include('error' => 'conversation_not_pending', 'status' => 'open')
      expect(conversation.messages.outgoing).to be_empty
    end
  end
end
