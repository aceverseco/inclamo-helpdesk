# frozen_string_literal: true

FactoryBot.define do
  factory :inclamo_tiktok_shop_message_key, class: 'Inclamo::TiktokShopMessageKey' do
    shop_id { '7495000000000000001' }
    sequence(:message_id) { |n| "7300000000000000#{format('%03d', n)}" }
    tiktok_conversation_id { '7400000000000000001' }
    kind { 'received' }
  end
end
