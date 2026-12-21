# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_shop_api_stubs')

# The TikTok Shop orders of a conversation's buyer (docs/ai-connector.md §5.5).
RSpec.describe Inclamo::TiktokShop::Orders do
  include TiktokShopApiStubs

  around { |example| with_modified_env(TiktokShopApiStubs::TIKTOK_APP_ENV) { example.run } }

  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox) }
  let(:conversation) do
    Inclamo::TiktokShop::Mapping.find_or_create_conversation!(
      connection, tiktok_conversation_id: '7400000000000000001', buyer: { user_id: TiktokShopApiStubs::BUYER_ID, nickname: 'Example Buyer' }
    )
  end
  let(:orders) { described_class.new(connection: connection, conversation: conversation) }

  it "lists only the buyer's orders, newest first, asking TikTok by the buyer's id" do
    seen = []
    stub_tiktok(:post, '/order/202309/orders/search', { 'orders' => [tiktok_order, tiktok_order(id: '576000000000000009', user_id: TiktokShopApiStubs::OTHER_BUYER_ID)] },
                seen: seen)

    expect(orders.list.map { |order| order[:id] }).to eq(['576000000000000001'])
    expect(JSON.parse(seen.sole.body)).to eq('buyer_user_id' => TiktokShopApiStubs::BUYER_ID)
    expect(tiktok_query(seen.sole).slice('page_size', 'sort_field', 'sort_order'))
      .to eq('page_size' => '10', 'sort_field' => 'create_time', 'sort_order' => 'DESC')
  end

  it 'presents an order in the fields of the contract, counting units and naming its package' do
    presented = described_class.present(tiktok_order(is_buyer_request_cancel: true))

    expect(presented).to eq(
      id: '576000000000000001', status: 'IN_TRANSIT', created_at: '2025-12-01T09:00:00Z', updated_at: '2025-12-02T10:00:00Z',
      total: { amount: '24.90', currency: 'GBP' },
      items: [{ product_id: '1729000000000000001', sku_id: '1729100000000000001', title: 'Desk lamp (Black)', quantity: 2 }],
      packages: [{ id: '1152000000000000001', status: 'FULFILLING', carrier: 'Example Post', tracking_number: 'TT000000001GB' }],
      after_sales: [{ type: 'CANCELLATION', status: 'REQUESTED' }]
    )
  end

  it "reads one of the buyer's orders with its tracking, newest event first" do
    stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order] })
    stub_tiktok(:get, '/fulfillment/202309/orders/576000000000000001/tracking', tiktok_tracking)

    order = orders.find('576000000000000001')

    expect(order[:status]).to eq('IN_TRANSIT')
    expect(order[:tracking]).to eq([{ time: '2025-12-02T10:00:00Z', description: 'Parcel at the local depot' },
                                    { time: '2025-12-01T12:00:00Z', description: 'Parcel collected by the carrier' }])
  end

  it "answers nothing for another buyer's order, an unknown order or an id that is not one" do
    stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order(user_id: TiktokShopApiStubs::OTHER_BUYER_ID)] })
    expect(orders.find('576000000000000001')).to be_nil

    stub_tiktok(:get, '/order/202507/orders', {}, code: 21_008_111)
    expect(orders.find('576000000000000001')).to be_nil

    expect(orders.find('../orders')).to be_nil
    expect(a_request(:get, %r{/tracking})).not_to have_been_made
  end

  it 'answers no tracking when TikTok has none for the order yet' do
    stub_tiktok(:get, '/fulfillment/202309/orders/576000000000000001/tracking', {}, code: 45_101_003)

    expect(orders.tracking('576000000000000001')).to eq([])
  end

  it 'reads nothing for a conversation whose buyer TikTok did not name' do
    conversation.update!(additional_attributes: conversation.additional_attributes.merge('tiktok_buyer_user_id' => TiktokShopApiStubs::OTHER_BUYER_ID))

    expect(described_class.new(connection: connection, conversation: conversation.reload).list).to eq([])
    expect(a_request(:post, %r{/order/202309/orders/search})).not_to have_been_made
  end

  it "raises TikTok's own failure for the caller to answer" do
    stub_tiktok(:post, '/order/202309/orders/search', {}, code: 36_009_003)

    expect { orders.list }.to raise_error(Inclamo::TiktokShop::Error::Unavailable)
  end
end
