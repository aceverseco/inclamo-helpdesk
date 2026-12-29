# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::Marketplaces::Pace do
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:feed) { Inclamo::Marketplaces::Values::Feed.new(key: 'orders', seconds: 60) }
  let(:row) { build(:inclamo_marketplace_feed) }

  before { travel_to(Time.utc(2026, 12, 28, 10, 0, 20)) }

  # The shortest and the longest of many, in seconds from now.
  def between(times = 300, &)
    Array.new(times, &).map { |time| time - Time.current }.minmax
  end

  it 'asks again after the interval, a tenth sooner or later, and never at one second for all' do
    least, most = between { described_class.poll_again_at(feed) }

    expect(least).to be_between(54, 58)
    expect(most).to be_between(62, 66)
  end

  it 'begins a list of many shops at any time of its first interval' do
    least, most = between { described_class.first_turn(feed) }

    expect(least).to be_between(0, 5)
    expect(most).to be_between(55, 60)
  end

  it 'doubles the wait with each failure up to fifteen minutes, and spreads it only downwards' do
    longest = [120, 240, 480, 900, 900, 900]

    longest.each.with_index(1) do |seconds, failures|
      least, most = between { described_class.after_failures(feed, failures) }

      expect(least).to be_between(seconds * 0.9, seconds * 0.95)
      expect(most).to be_between(seconds * 0.95, seconds)
    end
    expect(between(10) { described_class.after_failures(feed, 5000) }.last).to be <= 900
  end

  it 'asks a slow list no sooner after a failure than without one' do
    slow = feed.with(seconds: 3600)

    expect(between { described_class.after_failures(slow, 1) }).to eq([3600, 3600])
  end

  it 'gives a list that keeps failing its longer wait with the next turn too' do
    expect(between { described_class.next_turn(feed, row) }.last).to be <= 66
    row.failures = 3
    expect(between { described_class.next_turn(feed, row) }.first).to be >= 432
  end

  it 'tries a missing right every quarter of an hour' do
    least, most = between { described_class.after_missing_right }

    expect([least, most]).to match([be_between(810, 830), be_between(880, 900)])
  end

  describe 'after a platform asked to slow down' do
    def after(error)
      between { described_class.after_throttled(error) }
    end

    it 'waits as long as it named or a little longer, never less' do
      expect(after(errors::Throttled.new(retry_after: 3600))).to match([be_between(3600, 3640), be_between(3900, 3960)])
      expect(after(errors::EgressBlocked.new(retry_after: 1200)).first).to be >= 1200
      expect(after(errors::Throttled.new(retry_after: 0)).first).to be >= 1
    end

    # A method's calls come back one after another, and not with the minute.
    it 'goes on when the first call of a method is a minute old' do
      expect(after(errors::MethodOverBudget.new(retry_after: 4))).to match([be_between(4, 4.1), be_between(4.3, 4.4)])
    end

    it 'goes on in the next minute where it named nothing or the budget is used up, not all at once' do
      [errors::Throttled.new, errors::OverBudget.new(retry_after: 40)].each do |error|
        expect(after(error)).to match([be_between(40, 43), be_between(57, 60)])
      end
    end
  end

  describe 'the settings of the end-to-end tests' do
    let(:settings) { { INCLAMO_MARKETPLACE_POLL_SECONDS: '2', INCLAMO_MARKETPLACE_WAIT_SECONDS: '3' } }

    def seconds
      [described_class.poll_again_at(feed), described_class.after_failures(feed, 5), described_class.after_missing_right,
       described_class.read_again_at(3)].map { |time| time - Time.current } + [described_class.dispatch_seconds, described_class.own(1800)]
    end

    it 'change nothing outside the end-to-end environment' do
      with_modified_env(**settings, INCLAMO_E2E: nil) do
        expect(seconds).to match([be >= 54, be >= 810, be >= 810, 900, 30, 1800])
        expect(described_class.dispatch_cron).to eq('*/30 * * * * *')
      end
    end

    it 'shorten our own waits there, and none that a platform named' do
      with_modified_env(**settings, INCLAMO_E2E: '1') do
        expect(seconds).to match([be <= 2.2, be <= 3, be <= 3, 3, 2, 3])
        expect(described_class.dispatch_cron).to eq('*/2 * * * * *')
        expect(between { described_class.after_throttled(errors::Throttled.new(retry_after: 600)) }.first).to be >= 600
      end
    end

    it 'mean nothing when they are not a number of seconds' do
      ['', '0', '-5', 'soon', '1.5'].each do |value|
        with_modified_env(INCLAMO_MARKETPLACE_POLL_SECONDS: value, INCLAMO_MARKETPLACE_WAIT_SECONDS: value, INCLAMO_E2E: '1') do
          expect(seconds).to match([be >= 54, be >= 810, be >= 810, 900, 30, 1800]), value.inspect
        end
      end
    end
  end
end
