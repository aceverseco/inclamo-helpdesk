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

  before { stub_tiktok_after_sales }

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
    presented = described_class.present(tiktok_order)

    expect(presented).to eq(
      id: '576000000000000001', status: 'IN_TRANSIT', created_at: '2025-12-01T09:00:00Z', updated_at: '2025-12-02T10:00:00Z',
      total: { amount: '24.90', currency: 'GBP' },
      items: [{ product_id: '1729000000000000001', sku_id: '1729100000000000001', title: 'Desk lamp (Black)', quantity: 2 }],
      packages: [{ id: '1152000000000000001', status: 'FULFILLING', carrier: 'Example Post', tracking_number: 'TT000000001GB' }],
      after_sales: nil
    )
  end

  describe 'the after-sales requests' do
    let(:second) { '576000000000000002' }

    before do
      stub_tiktok(:post, '/order/202309/orders/search', { 'orders' => [tiktok_order, tiktok_order(id: second)] })
    end

    def after_sales_of(list)
      list.to_h { |order| [order[:id], order[:after_sales]] }
    end

    it 'names none for orders without a request, asking TikTok once for all the orders' do
      seen = []
      stub_tiktok_after_sales(seen: seen)

      expect(after_sales_of(orders.list)).to eq('576000000000000001' => [], second => [])
      expect(seen.map { |request| request.uri.path }).to contain_exactly('/return_refund/202602/cancellations/search', '/return_refund/202610/returns/search')
      expect(seen.map { |request| JSON.parse(request.body) }).to all(eq('order_ids' => ['576000000000000001', second]))
      expect(seen.map { |request| tiktok_query(request)['page_size'] }).to all(eq('50'))
    end

    it "names the buyer's cancellation request in TikTok's words" do
      stub_tiktok_after_sales(cancellations: [tiktok_cancellation(order_id: second)])

      expect(after_sales_of(orders.list)).to eq(
        '576000000000000001' => [],
        second => [{ id: '4035000000000000001', type: 'BUYER_CANCEL', status: 'CANCELLATION_REQUEST_PENDING' }]
      )
    end

    it 'names a return and refund request' do
      stub_tiktok_after_sales(returns: [tiktok_return(status: 'AWAITING_BUYER_SHIP')])

      expect(after_sales_of(orders.list)['576000000000000001'])
        .to eq([{ id: '4035100000000000001', type: 'RETURN_AND_REFUND', status: 'AWAITING_BUYER_SHIP' }])
    end

    it 'names a refund without return, newest request first, and leaves out a return TikTok edited into another' do
      stub_tiktok_after_sales(
        cancellations: [tiktok_cancellation(status: 'CANCELLATION_REQUEST_CANCEL', create_time: 1_764_600_000)],
        returns: [tiktok_return(id: '4035100000000000002', type: 'REFUND', create_time: 1_764_800_000),
                  tiktok_return(id: '4035100000000000001', type: 'REFUND', status: 'RETURN_OR_REFUND_REQUEST_CANCEL', next_return_id: '4035100000000000002'),
                  tiktok_return(id: '4035100000000000009', order_id: '576000000000000099')]
      )

      expect(after_sales_of(orders.list)['576000000000000001']).to eq(
        [{ id: '4035100000000000002', type: 'REFUND', status: 'RETURN_OR_REFUND_REQUEST_PENDING' },
         { id: '4035000000000000001', type: 'BUYER_CANCEL', status: 'CANCELLATION_REQUEST_CANCEL' }]
      )
    end

    it 'reads the next page while TikTok names one' do
      seen = []
      stub_request(:post, %r{\A#{Regexp.escape(TiktokShopApiStubs::TIKTOK_API)}/return_refund/202610/returns/search\?}).to_return do |request|
        seen << request
        page = tiktok_query(request)['page_token'].present? ? { 'return_orders' => [tiktok_return(order_id: second)] } : { 'next_page_token' => 'next' }
        { status: 200, body: { code: 0, message: 'Success', request_id: 'req-for-specs', data: page }.to_json }
      end

      expect(after_sales_of(orders.list)[second].pluck(:type)).to eq(['RETURN_AND_REFUND'])
      expect(seen.map { |request| tiktok_query(request)['page_token'] }).to eq([nil, 'next'])
    end

    it 'still answers the orders when TikTok does not answer for their requests, saying so and logging no buyer data' do
      stub_tiktok(:post, '/return_refund/202610/returns/search', {}, status: 503, code: 36_009_003)
      stub_tiktok(:get, '/order/202507/orders', { 'orders' => [tiktok_order] })
      stub_tiktok(:get, '/fulfillment/202309/orders/576000000000000001/tracking', tiktok_tracking)
      logged = []
      allow(Rails.logger).to receive(:warn) { |line| logged << line }

      expect(after_sales_of(orders.list)).to eq('576000000000000001' => nil, second => nil)
      expect(orders.find('576000000000000001')).to include(status: 'IN_TRANSIT', after_sales: nil, tracking: have_attributes(size: 2))
      expect(logged.grep(/after-sales not read/).size).to eq(2)
      expect(logged.grep(/after-sales not read/)).to all(include('Unavailable 36009003'))
      expect(logged.join).not_to include(TiktokShopApiStubs::BUYER_ID, '576000000000000001')
    end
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

  it 'raises a refusal that is not about the order, so nobody is told that there is no such order' do
    stub_tiktok(:get, '/order/202507/orders', {}, code: 36_009_001)

    expect { orders.find('576000000000000001') }.to raise_error(Inclamo::TiktokShop::Error::Refused)
    expect { orders.owned('576000000000000001') }.to raise_error(Inclamo::TiktokShop::Error::Refused)
  end

  it 'asks TikTok nothing for an id no order can have' do
    ['../orders', 'ORDER-1', '5760 00', '1' * 33].each { |id| expect(orders.owned(id)).to be_nil }
    expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made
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
