# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_reading')
require Rails.root.join('custom/spec/support/stop_anywhere')

# The process may be killed at any moment. Here it stops before each line of a
# reading in turn, with whatever was committed until then, and the next reading
# has to come to the same: every message filed once, none of the past.
RSpec.describe Inclamo::Marketplaces::Poll do
  include StopAnywhere

  include_context 'with a shop that is read'

  # Our own methods that a reading goes through, by one of the file each is in.
  let(:traced) do
    models = { described_class => :call, Inclamo::Marketplaces::Listing => :write!, Inclamo::MarketplaceThread => :read!,
               Inclamo::MarketplaceConnection => :while_connected }
    models.flat_map { |model, one| methods_beside(model, one) } + [described_class.method(:call), method(:file_for_specs)]
  end
  let(:expected) { ['After the past', 'New one', 'New two', 'Goes on'] }

  before do
    travel_to(Time.utc(2026, 12, 28, 10, 0, 0))
    # All the readings here are in one minute.
    allow(test_market).to receive(:requests_per_minute).and_return(1_000_000)
  end

  # A killed process does not give its lock back; it ends by itself.
  def lock_runs_out
    Redis::Alfred.delete("inclamo:marketplace:poll:#{shop.id}")
  end

  # The past, one dialog that went on since the shop was connected, new ones,
  # and a second list; two dialogs a page.
  def write_dialogs
    market.page_size = 2
    market.write('101:1', 'Long ago', at: 3.days.ago)
    market.write('101:2', 'After the past', at: 1.hour.ago)
    market.write('101:3', 'New one', at: 30.minutes.ago)
    market.write('101:4', 'New two', at: 20.minutes.ago, feed: 'reviews')
    market.write('101:3', 'Goes on', at: 10.minutes.ago)
  end

  # In parts, each with a transaction of its own: a great many savepoints in one
  # make the database slow.
  parts = 3
  [false, true].product((0...parts).to_a).each do |in_lists, part|
    it "loses nothing and doubles nothing wherever it stops, #{in_lists ? 'messages in the list' : 'messages asked for'}, part #{part + 1}" do
      write_dialogs
      market.in_lists = in_lists
      shop
      steps = nil
      in_a_world_of_its_own { steps = up_to { poll } }
      stops = stops(steps, last: in_lists)
      expect(stops.size).to be > 80

      stops.each_slice(parts).filter_map { |slice| slice[part] }.each do |stop|
        in_a_world_of_its_own do
          lock_runs_out
          up_to(stop) { poll }
          lock_runs_out
          poll(due_at: 1.minute.from_now)

          expect(filed(shop)).to match_array(expected), "stopped before #{steps[stop - 1]}, step #{stop}: #{filed(shop).inspect}"
          expect(shop.threads.waiting).to be_empty
        end
      end
    end
  end
end
