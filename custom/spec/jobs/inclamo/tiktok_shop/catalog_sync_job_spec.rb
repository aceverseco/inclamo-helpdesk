# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_shop_api_stubs')

# The daily read of connected shops' TikTok listings (capability tiktok-shop-channel).
RSpec.describe Inclamo::TiktokShop::CatalogSyncJob do
  include TiktokShopApiStubs

  around { |example| with_modified_env(TiktokShopApiStubs::TIKTOK_APP_ENV) { example.run } }

  let!(:connected) { create(:inclamo_tiktok_shop_connection) }
  let!(:revoked) { create(:inclamo_tiktok_shop_connection, status: 'revoked', access_token: nil, refresh_token: nil) }

  it 'gives each connected shop a job of its own' do
    expect { described_class.perform_now }.to have_enqueued_job(described_class).with(connected.id).exactly(:once)
    expect(described_class).not_to have_been_enqueued.with(revoked.id)
  end

  it "reads one shop's live listing into its map" do
    stub_tiktok(:post, '/product/202502/products/search', { 'products' => [{ 'id' => '1729000000000000001' }] })
    stub_tiktok(:get, '/product/202309/products/1729000000000000001', tiktok_product)
    stub_const('Inclamo::TiktokShop::Products::PACE', 0)

    described_class.perform_now(connected.id)

    expect(connected.products.live.pluck(:sku_id, :price_amount)).to eq([%w[1729100000000000001 24.90]])
  end

  it 'reads nothing for a shop that is not connected, and keeps the map when TikTok refuses' do
    described_class.perform_now(revoked.id)
    expect(a_request(:any, /tiktokglobalshop/)).not_to have_been_made

    stub_tiktok(:post, '/product/202502/products/search', {}, code: 105_002, status: 401)
    expect(described_class.perform_now(connected.id)).to be_nil
  end
end
