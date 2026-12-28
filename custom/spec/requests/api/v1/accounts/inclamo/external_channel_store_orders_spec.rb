# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/shopify_stubs')

# The connected store's orders do not apply in a conversation of an external
# channel (docs/behavior/external-channels), shown on TikTok Shop: the
# dashboard offers nothing of the store there, and a client that asks for it
# anyway is refused before the store is called.
RSpec.describe "The store's orders in an external channel's conversation", type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:shop) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
  let(:conversation) do
    Inclamo::TiktokShop::Mapping.find_or_create_conversation!(
      shop, tiktok_conversation_id: '7400000000000000001', buyer: { user_id: '7000000000000000001', nickname: 'Test Buyer' }
    )
  end
  let(:order_id) { 'gid://shopify/Order/1001' }
  let(:base) { "/api/v1/accounts/#{account.id}/inclamo/shopify/conversations/#{conversation.display_id}" }

  before { create(:inclamo_shopify_connection, account: account) }

  def call(verb, path, params = {})
    public_send(verb, "#{base}/#{path}", params: params, headers: admin.create_new_auth_token, as: (:json unless verb == :get))
    response.parsed_body
  end

  it 'answers a lookup, the marks, a customer and a tie with a conflict that names the reason' do
    asked = [[:get, 'lookup', { number: '1001' }], [:get, 'marks', { order_id: order_id }],
             [:post, 'customer', { customer_id: 'gid://shopify/Customer/1' }], [:put, 'order', { order_id: order_id }]]

    asked.each do |verb, path, params|
      expect(call(verb, path, params)).to eq('error' => 'tiktok_shop_conversation'), path
      expect(response).to have_http_status(:conflict), path
    end
    expect(conversation.contact.reload.custom_attributes).not_to have_key(Inclamo::Shopify::CustomerMatcher::REMEMBERED)
    expect(conversation.reload.custom_attributes).not_to have_key('shopify_order_id')
    expect(a_request(:any, /myshopify/)).not_to have_been_made
  end

  it "refuses a person's action on an order, and records that it was refused" do
    body = call(:post, 'actions', { action_name: 'cancel', action_id: 'external-cancel-0001', order_id: order_id, params: { refund: true } })

    expect(response).to have_http_status(:unprocessable_entity)
    expect(body).to include('outcome' => 'refused', 'refusal' => 'tiktok_shop_conversation')
    expect(Inclamo::OrderAction.find_by(action_id: 'external-cancel-0001')).to have_attributes(outcome: 'refused')
    expect(a_request(:any, /myshopify/)).not_to have_been_made
  end

  it 'refuses the previews of an action and a new order' do
    call(:post, 'actions/refund_preview', { order_id: order_id, params: {} })
    expect(response.body).to include('tiktok_shop_conversation')

    call(:post, 'actions/new_order_preview', { params: { lines: [] } })
    expect(response.body).to include('tiktok_shop_conversation')
    expect(a_request(:any, /myshopify/)).not_to have_been_made
  end

  it "puts nothing of the store's order into a reply, also when an attribute names one" do
    tie = { 'shopify_order_id' => order_id, 'shopify_order_number' => '#1001', 'shopify_order_tracking_number' => 'TT1' }
    conversation.update!(custom_attributes: conversation.custom_attributes.merge(tie))
    content = Inclamo::Shopify::OrderVariables::NAMES.map { |name| "{{order.#{name}}}" }.join('|')

    message = create(:message, account: account, inbox: conversation.inbox, conversation: conversation.reload, message_type: :outgoing, content: content)

    expect(message.content.delete('|').strip).to eq('')
    expect(a_request(:any, /myshopify/)).not_to have_been_made
  end

  describe 'an ordinary conversation of the same account, whatever its attribute says' do
    let(:conversation) { create(:conversation, account: account, custom_attributes: { 'inclamo_channel' => 'tiktok_shop' }) }

    it 'finds an order by its number' do
      stub_shopify_fixture(:orders_by_number, 'orders_by_number_others')
      stub_shopify(:customer_orders, data: { customer: nil })

      found = call(:get, 'lookup', { number: '#1004' })

      expect(response).to have_http_status(:ok)
      expect(found['order']).to include('number' => '#1004')
    end

    it 'lets a person act on an order' do
      member = account.account_users.find_by(user: admin)
      runner = Inclamo::Shopify::OrderActionRunner.new(account: account, account_user: member, conversation: conversation)

      expect(runner.send(:gate, 'cancel')).not_to eq('tiktok_shop_conversation')
    end
  end
end
