# frozen_string_literal: true

FactoryBot.define do
  factory :inclamo_marketplace_connection, class: 'Inclamo::MarketplaceConnection' do
    account
    platform { 'prom' }
    name { 'Example Shop' }
    sequence(:credentials) { |n| { 'token' => "marketplace-key-for-specs-#{n}" } }
    status { 'connected' }
    started_at { 2.minutes.ago }
    connected_at { Time.current }

    # With the shop's API inbox, as a connected shop has it.
    trait :with_inbox do
      inbox { create(:channel_api, account: account, hmac_mandatory: true, webhook_url: nil).inbox }
    end

    # As a sign-in at the platform leaves it: tokens in place of a key.
    trait :signed_in do
      platform { 'olx' }
      sequence(:external_account_id) { |n| "ua:#{4500 + n}" }
      sequence(:credentials) { |n| { 'access_token' => "access-for-specs-#{n}", 'refresh_token' => "refresh-for-specs-#{n}" } }
      credential_digest { Inclamo::Marketplaces.account_digest(platform, external_account_id) }
      credential_expires_at { 15.minutes.from_now }
      renewal_expires_at { 30.days.from_now }
      options { { 'country' => 'ua' } }
    end

    trait :with_feeds do
      after(:create) do |connection|
        Inclamo::Marketplaces.adapter_class(connection.platform).feeds(connection).each do |feed|
          create(:inclamo_marketplace_feed, connection: connection, key: feed.key)
        end
      end
    end

    # The platform no longer takes the key; it is kept until another one comes.
    trait :refused do
      status { 'refused' }
      problem { 'key_refused' }
      problem_at { Time.current }
    end

    trait :disconnected do
      credentials { nil }
      status { 'disconnected' }
      disconnected_at { Time.current }
    end
  end
end
