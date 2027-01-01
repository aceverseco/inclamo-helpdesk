# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

RSpec.describe Inclamo::Marketplaces::Dispatch do
  include_context 'with the test marketplace'
  include ActiveJob::TestHelper

  let(:shop) { create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'test') }
  let(:orders) { shop.feeds.find_by!(key: 'orders') }
  let(:reviews) { shop.feeds.find_by!(key: 'reviews') }

  before do
    travel_to(Time.utc(2026, 12, 28, 10, 0, 0))
    shop
  end

  # What a call queues: [[shop, its lists, when], ...].
  def dispatched
    clear_enqueued_jobs
    described_class.call
    enqueued_jobs.select { |job| job['job_class'] == 'Inclamo::Marketplaces::PollJob' }.map do |job|
      connection_id, feed_ids, = ActiveJob::Arguments.deserialize(job['arguments'])
      [connection_id, Inclamo::MarketplaceFeed.where(id: feed_ids).order(:key).pluck(:key), job[:at]&.then { |time| Time.zone.at(time) }]
    end
  end

  it 'queues one reading a shop for all its lists that are due, and moves their time on' do
    another = create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'test')
    shop.feeds.update_all(next_poll_at: 1.minute.ago)

    expect(dispatched).to contain_exactly([shop.id, %w[orders reviews], nil], [another.id, %w[orders reviews], nil])
    expect(orders.reload.next_poll_at).to be_between(54.seconds.from_now, 66.seconds.from_now)
    expect(reviews.reload.next_poll_at).to be_between(810.seconds.from_now, 990.seconds.from_now)
    expect(dispatched).to be_empty
  end

  it 'gives a list its own time, a little ahead of the next look at the schedule' do
    orders.update!(next_poll_at: 40.seconds.from_now)
    reviews.update!(next_poll_at: 50.seconds.from_now)

    expect(dispatched).to eq([[shop.id, ['orders'], 40.seconds.from_now]])
    expect(orders.reload.next_poll_at).to be_between(94.seconds.from_now, 106.seconds.from_now)
    expect(reviews.reload.next_poll_at).to eq(50.seconds.from_now)
  end

  it 'takes nothing ahead where it looks every few seconds' do
    shop.feeds.update_all(next_poll_at: 1.second.from_now)

    with_modified_env(INCLAMO_E2E: '1', INCLAMO_MARKETPLACE_POLL_SECONDS: '2') do
      expect(dispatched).to be_empty
      travel(1.second)
      expect(dispatched).to eq([[shop.id, %w[orders reviews], nil]])
    end
  end

  it 'makes up for a reading that was lost with the next one' do
    expect(dispatched.size).to eq(1)

    travel(1.minute)
    expect(dispatched.map(&:second)).to eq([['orders']])
  end

  it 'leaves alone a shop that is refused, disconnected or without an inbox, and one of a suspended account' do
    create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, :refused, platform: 'test')
    create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, :disconnected, platform: 'test')
    create(:inclamo_marketplace_connection, :with_feeds, platform: 'test')
    suspended = create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'test')
    suspended.account.suspended!

    expect(dispatched.map(&:first)).to eq([shop.id])

    suspended.account.active!
    expect(dispatched.map(&:first)).to eq([suspended.id])
  end

  it 'goes on without a list or a platform this version does not know' do
    create(:inclamo_marketplace_feed, connection: shop, key: 'of-a-later-version')
    unknown = create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'test')
    unknown.update_columns(platform: 'no-such-market')

    expect(dispatched).to eq([[shop.id, %w[orders reviews], nil]])
  end

  it 'leaves the lists of a platform whose dialogs are not read yet, and takes them once they are' do
    olx = create(:inclamo_marketplace_connection, :with_inbox, platform: 'olx')
    olx.feeds.create!(key: 'threads', next_poll_at: 1.minute.ago)
    allow(Inclamo::Marketplaces::Adapters::Olx).to receive(:reading_not_built?).and_return(true)

    expect(dispatched.map(&:first)).to eq([shop.id])
    expect(olx.feeds.sole.next_poll_at).to eq(1.minute.ago)

    allow(Inclamo::Marketplaces::Adapters::Olx).to receive(:reading_not_built?).and_return(false)
    expect(dispatched).to eq([[olx.id, ['threads'], nil]])
  end

  it 'keeps the longer wait of a list that fails' do
    orders.update!(failures: 3)

    dispatched

    expect(orders.reload.next_poll_at).to be_between(432.seconds.from_now, 480.seconds.from_now)
    expect(reviews.reload.next_poll_at).to be > 800.seconds.from_now
  end
end
