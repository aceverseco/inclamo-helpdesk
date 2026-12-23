# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_shop_api_stubs')

# A shop's map of its TikTok listing (capability tiktok-shop-channel).
RSpec.describe Inclamo::TiktokShop::Products do
  include TiktokShopApiStubs

  around { |example| with_modified_env(TiktokShopApiStubs::TIKTOK_APP_ENV) { example.run } }

  let(:connection) { create(:inclamo_tiktok_shop_connection) }
  let(:paused) { [] }
  let(:products) { described_class.new(connection, pause: ->(seconds) { paused << seconds }) }

  def row(**attributes)
    create(:inclamo_tiktok_shop_product, connection: connection, **attributes)
  end

  describe '#search' do
    it 'offers only live products, by title words, at most 10' do
      row(title: 'Desk lamp (Black)')
      row(title: 'Desk lamp (White)', status: 'SELLER_DEACTIVATED')
      row(title: 'Floor lamp')
      12.times { |n| row(title: "Desk lamp #{n}", seller_sku: "LAMP-#{n}") }

      expect(products.search('lamp desk').map(&:title)).to all(include('Desk lamp'))
      expect(products.search('desk lamp').size).to eq(10)
      expect(products.search('White')).to be_empty
    end

    it "finds a store's product by TikTok's external SKU id first, then the seller SKU, then the barcode" do
      by_barcode = row(title: 'Lamp C', barcode: '44000000000001')
      by_sku = row(title: 'Lamp B', seller_sku: '44000000000001')
      by_external = row(title: 'Lamp A', external_sku_id: '44000000000001')

      expect(products.search('44000000000001')).to eq([by_external, by_sku, by_barcode])
      expect(products.search('gid://shopify/ProductVariant/44000000000001').first).to eq(by_external)
      expect(products.search('lamp-blk')).to be_empty
    end

    it 'syncs a shop searched before it was ever synced' do
      expect { products.search('lamp') }.to have_enqueued_job(Inclamo::TiktokShop::CatalogSyncJob).with(connection.id)

      row(title: 'Desk lamp')
      expect { products.search('lamp') }.not_to have_enqueued_job(Inclamo::TiktokShop::CatalogSyncJob)
    end
  end

  describe '#live_product' do
    it "reads the product from TikTok now, writes its SKUs and answers it while it is live" do
      stub_tiktok(:get, '/product/202309/products/1729000000000000001', tiktok_product)

      found = products.live_product('1729000000000000001')

      expect(found).to have_attributes(sku_id: '1729100000000000001', title: 'Desk lamp', price_amount: '24.90', price_currency: 'GBP', stock: 12,
                                       external_sku_id: '44000000000001', seller_sku: 'LAMP-BLK', barcode: '05000000000017', status: 'ACTIVATE')
    end

    it 'answers nothing for a product taken down on TikTok since the last sync, and the map forgets it as live' do
      row(product_id: '1729000000000000001', sku_id: '1729100000000000001')
      stub_tiktok(:get, '/product/202309/products/1729000000000000001', tiktok_product(status: 'SELLER_DEACTIVATED'))

      expect(products.live_product('1729000000000000001')).to be_nil
      expect(connection.products.live).to be_empty
    end

    it 'answers nothing for a product TikTok does not know' do
      stub_tiktok(:get, '/product/202309/products/1729000000000000009', {}, code: 12_052_032)

      expect(products.live_product('1729000000000000009')).to be_nil
      expect(products.live_product('LAMP-BLK')).to be_nil
    end

    it 'answers nothing for a product that is not listed in the shop, or not available in its status' do
      [12_052_048, 12_052_901].each do |code|
        stub_tiktok(:get, '/product/202309/products/1729000000000000009', {}, code: code)
        expect(products.live_product('1729000000000000009')).to be_nil
      end
    end

    it 'raises a refusal that says nothing about the product' do
      stub_tiktok(:get, '/product/202309/products/1729000000000000009', {}, code: 36_009_001)

      expect { products.live_product('1729000000000000009') }.to raise_error(Inclamo::TiktokShop::Error::Refused)
    end
  end

  describe '#sync!' do
    let(:lamp) do
      tiktok_product(skus: [tiktok_sku(id: '1729100000000000001', seller_sku: 'LAMP-BLK', price: '24.90', quantity: 12, value: 'Black'),
                            tiktok_sku(id: '1729100000000000002', seller_sku: 'LAMP-WHT', price: '26.00', quantity: 0, value: 'White',
                                       sku_status: 'DEACTIVATED')])
    end
    let(:mug) { tiktok_product(id: '1729000000000000002', title: 'Mug', skus: [tiktok_sku(id: '1729100000000000003', seller_sku: 'MUG-1', price: '8.50')]) }

    it "reads every live product page by page, with TikTok's price and stock, and removes what is no longer live" do
      gone = row(product_id: '1729000000000000077', sku_id: '1729100000000000077')
      seen = []
      stub_request(:post, %r{\A#{TiktokShopApiStubs::TIKTOK_API}/product/202502/products/search\?}).to_return do |request|
        seen << request
        page = tiktok_query(request)['page_token'].present? ? { 'products' => [{ 'id' => '1729000000000000002' }] } : { 'products' => [{ 'id' => '1729000000000000001' }], 'next_page_token' => 'page-2' }
        { status: 200, body: { code: 0, message: 'Success', request_id: 'r', data: page }.to_json, headers: { 'Content-Type' => 'application/json' } }
      end
      stub_tiktok(:get, '/product/202309/products/1729000000000000001', lamp)
      stub_tiktok(:get, '/product/202309/products/1729000000000000002', mug)

      expect(products.sync!).to eq(3)

      expect(seen.map { |request| JSON.parse(request.body) }).to all(eq('status' => 'ACTIVATE'))
      expect(seen.map { |request| tiktok_query(request)['page_size'] }).to all(eq('100'))
      expect(connection.products.order(:sku_id).map { |one| [one.title, one.price_amount, one.stock, one.status] }).to eq(
        [['Desk lamp (Black)', '24.90', 12, 'ACTIVATE'], ['Desk lamp (White)', '26.00', 0, 'DEACTIVATED'], ['Mug', '8.50', 5, 'ACTIVATE']]
      )
      expect(connection.products.live.pluck(:seller_sku)).to contain_exactly('LAMP-BLK', 'MUG-1')
      expect(Inclamo::TiktokShopProduct.exists?(gone.id)).to be(false)
      expect(paused).to eq([described_class::PACE, described_class::PACE])
    end

    it 'keeps what the map knew of a product TikTok did not answer for' do
      kept = row(product_id: '1729000000000000002', sku_id: '1729100000000000003', title: 'Mug')
      stub_tiktok(:post, '/product/202502/products/search', { 'products' => [{ 'id' => '1729000000000000001' }, { 'id' => '1729000000000000002' }] })
      stub_tiktok(:get, '/product/202309/products/1729000000000000001', lamp)
      stub_tiktok(:get, '/product/202309/products/1729000000000000002', {}, status: 503, code: 36_009_003)

      products.sync!

      expect(kept.reload.title).to eq('Mug')
    end

    it 'removes nothing when the listing could not be read to its end' do
      kept = row(product_id: '1729000000000000077', sku_id: '1729100000000000077')
      stub_tiktok(:post, '/product/202502/products/search', {}, status: 429, code: 36_009_002)

      expect { products.sync! }.to raise_error(Inclamo::TiktokShop::Error::Throttled)
      expect(Inclamo::TiktokShopProduct.exists?(kept.id)).to be(true)
      expect(paused).to eq([described_class::THROTTLE_WAIT])
    end
  end
end
