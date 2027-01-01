# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_reading')

# A platform may switch a key off that nobody uses. The lists use it every
# minute; while all of them fail, one small call does.
RSpec.describe Inclamo::Marketplaces::Poll do
  include_context 'with a shop that is read'

  let(:errors) { Inclamo::Marketplaces::Error }
  let(:broken) { errors::Unavailable.new('test answered 500') }

  before do
    travel_to(Time.utc(2026, 12, 28, 10, 0, 0))
    read_before
    travel_to(Time.utc(2026, 12, 28, 10, 0, 0))
    test_market.dies_unused = true
    market.failures[:list] = broken
  end

  # Readings a quarter of an hour apart, as a shop whose lists fail has them;
  # the times of the calls that keep the key.
  def kept_at(hours)
    (hours * 4).to_i.times.filter_map do
      travel(15.minutes)
      test_market.calls.clear
      poll
      Time.current.strftime('%H:%M') if calls(:keep_alive).any?
    end
  end

  it 'uses the key after six hours without a list, not before, and again after six more' do
    expect(kept_at(13)).to eq(%w[16:00 22:00])
    expect(shop.reload).to have_attributes(status: 'connected', problem: 'no_answer', last_success_at: Time.utc(2026, 12, 28, 22, 0, 0))
  end

  it 'does not while one of the lists comes' do
    market.failures.clear
    market.failures[[:list, 'orders']] = broken

    expect(kept_at(7)).to be_empty
  end

  it 'does not where a key lives without use' do
    test_market.dies_unused = false

    expect(kept_at(7)).to be_empty
  end

  it 'tries again at the next reading when the call fails as well' do
    market.failures[:keep_alive] = broken
    expect(kept_at(6.5)).to eq(%w[16:00 16:15 16:30])
    market.failures.delete(:keep_alive)

    expect(kept_at(1)).to eq(%w[16:45])
    expect(shop.reload.status).to eq('connected')
  end

  it 'leaves the shop alone for as long as the platform asks to slow down instead' do
    market.failures[:keep_alive] = errors::Throttled.new('test answered 429', retry_after: 3600)
    travel(6.hours)

    poll

    expect(shop.feeds.pluck(:next_poll_at)).to all(be >= 1.hour.from_now)
    expect(shop.reload).to have_attributes(status: 'connected', last_success_at: 6.hours.ago)
  end

  it 'stops the shop when the platform refuses the key itself' do
    market.failures[:keep_alive] = errors::Unauthorized.new('test answered 401')
    travel(6.hours)

    poll

    expect(shop.reload).to have_attributes(status: 'refused', problem: 'key_refused')
  end
end
