# frozen_string_literal: true

FactoryBot.define do
  factory :inclamo_tiktok_shop_connection, class: 'Inclamo::TiktokShopConnection' do
    account
    sequence(:shop_id) { |n| "7495000000000000#{format('%03d', n)}" }
    shop_cipher { 'ROW_shop-cipher-for-specs' }
    shop_name { 'Example TikTok Shop' }
    shop_region { 'GB' }
    seller_base_region { 'GB' }
    access_token { 'tiktok-access-token-for-specs' }
    access_token_expires_at { 6.days.from_now }
    refresh_token { 'tiktok-refresh-token-for-specs' }
    refresh_token_expires_at { 60.days.from_now }
    granted_scopes { %w[seller.authorization.info seller.customer_service seller.order.info seller.fulfillment.basic seller.product.basic] }
    status { 'connected' }
    connected_at { Time.current }

    # With the shop's API inbox, as a connected shop has it.
    trait :with_inbox do
      after(:create) do |connection|
        connection.update!(inbox: Inclamo::TiktokShop::Mapping.create_inbox!(connection))
      end
    end
  end
end
