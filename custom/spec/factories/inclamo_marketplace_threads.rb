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

    # What everybody reads: it is no dialog and never waits to be read.
    trait :question do
      kind { 'question' }
      sequence(:external_id) { |n| "item-comment:#{90_000 + n}" }
      seen_marker { nil }
      subject_type { 'product' }
      subject_id { '501' }
      subject_title { 'Example Lamp' }
    end

    trait :shop_review do
      question
      kind { 'review' }
      sequence(:external_id) { |n| "market-review:#{90_000 + n}" }
      subject_type { nil }
      subject_id { nil }
      subject_title { nil }
    end
  end
end
