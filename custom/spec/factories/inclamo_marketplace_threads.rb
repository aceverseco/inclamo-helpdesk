# frozen_string_literal: true

FactoryBot.define do
  # A dialog that waits to be read.
  factory :inclamo_marketplace_thread, class: 'Inclamo::MarketplaceThread' do
    connection factory: :inclamo_marketplace_connection
    kind { 'chat' }
    sequence(:external_id) { |n| "#{n}_500_buyer" }
    sequence(:seen_marker, &:to_s)
    last_message_at { Time.current }

    trait :read do
      read_marker { seen_marker }
    end
  end
end
