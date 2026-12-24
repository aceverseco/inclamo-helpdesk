# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::TiktokShopProduct do
  let(:connection) { create(:inclamo_tiktok_shop_connection) }

  it 'keeps one row per SKU of a shop, and knows what is live' do
    live = create(:inclamo_tiktok_shop_product, connection: connection, sku_id: '1729199999999999001')
    create(:inclamo_tiktok_shop_product, connection: connection, status: 'SELLER_DEACTIVATED')

    expect(build(:inclamo_tiktok_shop_product, connection: connection, sku_id: '1729199999999999001')).not_to be_valid
    expect(described_class.live).to eq([live])
    expect(live).to be_live
    expect(connection.products.count).to eq(2)
  end
end
