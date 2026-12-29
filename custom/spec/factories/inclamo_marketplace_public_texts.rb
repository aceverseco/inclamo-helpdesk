# frozen_string_literal: true

FactoryBot.define do
  # A buyer's question that buyers can read.
  factory :inclamo_marketplace_public_text, class: 'Inclamo::MarketplacePublicText' do
    thread factory: [:inclamo_marketplace_thread, :question]
    sequence(:external_id) { |n| (91_000 + n).to_s }
    author { 'buyer' }
    author_name { 'Pat Example' }
    text { 'Is it warm?' }
    state { 'published' }
    written_at { Time.current }

    # An answer from the platform's cabinet.
    trait :of_shop do
      author { 'shop' }
      author_name { nil }
      text { 'Yes, it is.' }
    end

    # An answer that left from here and that the platform has not named.
    trait :unnamed do
      of_shop
      external_id { nil }
      state { 'unknown' }
      reason { 'unlisted' }
      sequence(:operation_id) { |n| "press-#{n}" }
      check_at { 1.minute.from_now }
    end
  end
end
