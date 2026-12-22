# frozen_string_literal: true

FactoryBot.define do
  factory :inclamo_tiktok_shop_product, class: 'Inclamo::TiktokShopProduct' do
    connection factory: :inclamo_tiktok_shop_connection
    sequence(:product_id) { |n| "1729000000000000#{format('%03d', n)}" }
    sequence(:sku_id) { |n| "1729100000000000#{format('%03d', n)}" }
    seller_sku { 'LAMP-001' }
    title { 'Desk lamp' }
    price_amount { '24.90' }
    price_currency { 'GBP' }
    stock { 12 }
    status { 'ACTIVATE' }
    synced_at { Time.current }
  end
end
