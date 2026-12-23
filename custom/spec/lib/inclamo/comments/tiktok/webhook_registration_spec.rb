# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# The address TikTok sends an app's comment events to, one for all its accounts
# (capability social-comments).
RSpec.describe Inclamo::Comments::Tiktok::WebhookRegistration do
  include TiktokCommentsStubs

  around { |example| with_tiktok_comments { example.run } }

  let(:ours) { 'https://helpdesk.example.com/inclamo/comments/tiktok/webhook' }
  let(:comment_account) { connect_tiktok(create(:account), authorization: { webhook_since: nil }) }
  let(:authorization) { comment_account.authorization }
  let(:seen) { [] }

  before { authorization }

  it "gives TikTok this installation's address when it has none, for all posts" do
    asked = []
    stub_tiktok(:get, 'business/webhook/list', { event_type: 'COMMENT' }, seen: asked)
    stub_tiktok(:post, 'business/webhook/update', { callback_url: ours }, seen: seen)

    expect(described_class.sync).to eq(:registered)

    app = { 'app_id' => TiktokCommentsStubs::APP_ID, 'secret' => TiktokCommentsStubs::APP_SECRET, 'event_type' => 'COMMENT' }
    expect(tiktok_query(asked.sole)).to eq(app)
    expect(tiktok_json(seen.sole)).to eq(app.merge('callback_url' => ours))
    expect(authorization.reload.webhook_since).to be_within(1.minute).of(Time.current)
    expect(comment_account.reload).to have_attributes(subscription: 'subscribed', subscription_error: nil)
  end

  it 'sends nothing when the address is there, and keeps since when it hears events' do
    authorization.update!(webhook_since: 3.days.ago)
    stub_tiktok(:get, 'business/webhook/list', { callback_url: ours })
    change = stub_tiktok(:post, 'business/webhook/update')

    expect(described_class.sync).to eq(:registered)

    expect(change).not_to have_been_requested
    expect(authorization.reload.webhook_since).to be_within(1.minute).of(3.days.ago)
  end

  # TikTok's registration of an app, as its pages describe the calls: an address
  # given again keeps the posts that were listed with it, and only a deletion
  # takes them away.
  def stub_registration(**kept)
    stub_tiktok(:get, 'business/webhook/list') { kept }
    stub_tiktok(:post, 'business/webhook/update') { |request| kept.merge!(callback_url: tiktok_json(request)['callback_url']) }
    stub_tiktok(:post, 'business/webhook/delete') { kept.dup.tap { kept.clear } }
    kept
  end

  it 'hears of every post again where somebody had asked for the events of some posts only' do
    kept = stub_registration(callback_url: ours, item_list: ['7300000000000000001'])

    expect(described_class.sync).to eq(:registered)

    expect(kept).to eq(callback_url: ours)
    expect(comment_account.reload).to have_attributes(subscription: 'subscribed', subscription_error: nil)
    expect(authorization.reload.webhook_since).to be_present
  end

  it 'does not count on events that come for some posts only' do
    authorization.update!(webhook_since: 1.day.ago)
    stub_tiktok(:get, 'business/webhook/list', { callback_url: ours, item_list: ['7300000000000000001'] })
    stub_tiktok(:post, 'business/webhook/delete')
    stub_tiktok(:post, 'business/webhook/update', { callback_url: ours, item_list: ['7300000000000000001'] })

    expect(described_class.sync).to eq(:failed)

    expect(authorization.reload.webhook_since).to be_nil
    expect(comment_account.reload).to have_attributes(subscription: 'refused', subscription_error: 'webhook_refused')
  end

  it "never takes another installation's address away, and says that events do not come here" do
    stub_tiktok(:get, 'business/webhook/list', { callback_url: 'https://another.example.com/hook' })
    change = stub_tiktok(:post, 'business/webhook/update')

    expect(described_class.sync).to eq(:elsewhere)

    expect(change).not_to have_been_requested
    expect(comment_account.reload).to have_attributes(subscription: 'refused', subscription_error: 'webhook_elsewhere')
    expect(authorization.reload.webhook_since).to be_nil
  end

  it 'tells a refusal, and changes nothing that was known when TikTok does not answer' do
    stub_tiktok(:get, 'business/webhook/list', {}, code: 40_001)
    expect(described_class.sync).to eq(:failed)
    expect(comment_account.reload.subscription_error).to eq('webhook_refused')

    authorization.reload.update!(webhook_since: 1.day.ago)
    stub_request(:get, %r{/business/webhook/list/}).to_timeout
    expect(described_class.sync).to eq(:failed)
    expect(authorization.reload.webhook_since).to be_present
  end

  it 'takes its own address back when the platform is turned off, and only its own' do
    address = ours
    stub_tiktok(:get, 'business/webhook/list') { { callback_url: address } }
    removal = stub_tiktok(:post, 'business/webhook/delete')
    described_class.sync

    with_modified_env(INCLAMO_COMMENTS_TIKTOK: 'false') do
      address = 'https://another.example.com/hook'
      expect(described_class.sync).to eq(:removed)
      expect(removal).not_to have_been_requested
      # Nothing is asked again every hour afterwards.
      expect(described_class.sync).to eq(:nothing)
    end

    address = ours
    described_class.sync
    with_modified_env(INCLAMO_COMMENTS_TIKTOK: 'false') { expect(described_class.sync).to eq(:removed) }
    expect(removal).to have_been_requested.once
  end

  it 'asks nothing without a connected account or without the app' do
    with_modified_env(TIKTOK_BUSINESS_APP_ID: '') { expect(described_class.sync).to eq(:nothing) }
    authorization.end!('disconnected')
    expect(described_class.sync).to eq(:nothing)
  end
end
