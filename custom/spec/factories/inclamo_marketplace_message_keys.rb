# frozen_string_literal: true

FactoryBot.define do
  factory :inclamo_marketplace_message_key, class: 'Inclamo::MarketplaceMessageKey' do
    thread factory: :inclamo_marketplace_thread
    kind { 'received' }
    sequence(:external_id) { |n| (7000 + n).to_s }
  end
end
