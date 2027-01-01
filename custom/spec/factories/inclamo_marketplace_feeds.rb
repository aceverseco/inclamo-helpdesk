# frozen_string_literal: true

FactoryBot.define do
  factory :inclamo_marketplace_feed, class: 'Inclamo::MarketplaceFeed' do
    connection factory: :inclamo_marketplace_connection
    key { 'prom' }
  end
end
