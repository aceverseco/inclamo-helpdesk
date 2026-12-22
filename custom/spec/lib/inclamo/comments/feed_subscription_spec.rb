# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')
require Rails.root.join('custom/spec/support/page_subscription_stub')

# A Page's subscription to its feed: when Facebook is asked, and what its answer
# leaves on the account (capability social-comments).
RSpec.describe Inclamo::Comments::FeedSubscription do
  include MetaCommentsStubs
  include PageSubscriptionStub

  let(:now) { Time.zone.local(2026, 12, 20, 10) }
  let(:account) { create(:account) }
  let!(:inbox) { travel_to(now - 1.day) { connect_page(account) } }
  let(:record) { create(:inclamo_comment_account, :with_inbox, account: account, external_id: MetaCommentsStubs::PAGE_ID, direct_inbox: inbox) }

  around { |example| with_comments_on { example.run } }

  def sync(at: now, **options)
    travel_to(at) { described_class.new(Inclamo::CommentAccount.find(record.id)).sync(**options) }
    record.reload
  end

  it 'adds the feed and keeps the fields of direct messages' do
    page = stub_page_subscription

    expect(sync).to have_attributes(subscription: 'subscribed', subscription_error: nil, subscription_checked_at: now)
    expect(page.fields).to eq([*PageSubscriptionStub::MESSAGES, 'feed'])
  end

  it 'asks again only after a new sign-in, or when an administrator asks' do
    page = stub_page_subscription
    sync
    expect { sync(at: now + 3.days) }.not_to(change(page, :reads))

    travel_to(now + 4.days) { inbox.channel.update!(page_access_token: 'new-page-token-for-specs') }
    expect { sync(at: now + 5.days) }.to(change(page, :reads))
    expect { sync(at: now + 6.days) }.not_to(change(page, :reads))
    expect { sync(at: now + 6.days, ask_again: true) }.to(change(page, :reads))
  end

  it 'leaves messages subscribed when Facebook refuses, and says why and since when' do
    refused = refuse_page_subscription(200, message: 'Requires pages_read_user_content')
    allow(Rails.logger).to receive(:warn)

    expect(sync).to have_attributes(subscription: 'refused', subscription_error: 'permission_missing', unread_since: now)
    expect(refused.map(&:method)).to eq([:get])
    expect(Rails.logger).to have_received(:warn).with(a_string_matching(/comment account #{record.id} was not changed: .*PermissionMissing code=200 trace_id=/))
    expect(Rails.logger).not_to have_received(:warn).with(a_string_including(MetaCommentsStubs::PAGE_TOKEN))

    sync(at: now + 1.hour, ask_again: true)
    expect(record).to have_attributes(subscription: 'refused', unread_since: now)
    expect(refused.size).to eq(2)

    travel_to(now + 2.hours) { inbox.channel.touch }
    expect(sync(at: now + 3.hours).unread_since).to eq(now + 3.hours)
  end

  it 'takes an answer without the feed for a refusal' do
    page = stub_page_subscription(takes_feed: false)

    expect(sync).to have_attributes(subscription: 'refused', subscription_error: 'platform_refused')
    expect(page.fields).to eq(PageSubscriptionStub::MESSAGES)
  end

  it 'asks again on the next run when Facebook does not answer' do
    stub_request(:get, /subscribed_apps/).to_timeout
    expect(sync).to have_attributes(subscription: nil, subscription_error: 'outcome_unknown', subscription_checked_at: nil, unread_since: nil)

    stub_page_subscription
    expect(sync(at: now + 5.minutes)).to have_attributes(subscription: 'subscribed', subscription_error: nil)
  end

  it "asks nothing for a Page Chatwoot marked as needing a new sign-in, and tells it from a token Facebook refused" do
    page = stub_page_subscription
    Redis::Alfred.set(inbox.channel.send(:reauthorization_required_key), true)
    sync
    expect(page.reads).to eq(0)
    expect(described_class.sign_in_refused?(inbox.id)).to be(false)

    inbox.channel.reauthorized!
    refuse_page_subscription(190, status: 400)
    expect(sync).to have_attributes(subscription: nil, subscription_error: 'page_sign_in', subscription_checked_at: now)
    expect(described_class.sign_in_refused?(inbox.id)).to be(true)
  end

  describe 'taking the feed back' do
    let(:turned_off) { record.update!(enabled: false, subscription_checked_at: nil) }

    before do
      stub_page_subscription
      sync
      turned_off
    end

    it 'keeps the fields of direct messages, and asks nothing once it is done' do
      page = stub_page_subscription(fields: [*PageSubscriptionStub::MESSAGES, 'feed'])

      expect(sync).to have_attributes(subscription: nil, subscription_error: nil, subscription_checked_at: nil)
      expect(page.fields).to eq(PageSubscriptionStub::MESSAGES)
      expect { sync(at: now + 1.day) }.not_to(change(page, :reads))
    end

    it 'is tried again an hour later when Facebook refuses' do
      refused = refuse_page_subscription(200)

      expect(sync).to have_attributes(subscription: 'subscribed', subscription_error: 'permission_missing', subscription_checked_at: now)
      sync(at: now + 30.minutes)
      expect(refused.size).to eq(1)
      sync(at: now + 61.minutes)
      expect(refused.size).to eq(2)
    end
  end

  it 'has nothing to take back after a refusal' do
    refused = refuse_page_subscription(200)
    sync
    record.update!(enabled: false)

    expect(sync).to have_attributes(subscription: nil, subscription_error: nil, unread_since: nil)
    expect(refused.size).to eq(1)
  end

  it 'leaves the answer unchecked when the switch was turned meanwhile' do
    stub_request(:get, /subscribed_apps/).to_return do
      Inclamo::CommentAccount.where(id: record.id).update_all(enabled: false) # rubocop:disable Rails/SkipsModelValidations
      { status: 200, body: { data: [{ id: MetaCommentsStubs::META_APP_ID, subscribed_fields: ['feed'] }] }.to_json }
    end

    expect(sync).to have_attributes(subscription: 'subscribed', subscription_checked_at: nil)
    page = stub_page_subscription(fields: [*PageSubscriptionStub::MESSAGES, 'feed'])
    expect(sync(at: now + 5.minutes).subscription).to be_nil
    expect(page.fields).to eq(PageSubscriptionStub::MESSAGES)
  end
end
