# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_reading')

# One reading of a shop: its lists, then the dialogs that wait. What goes wrong
# is in poll_failures_spec.rb, a process that stops in poll_crash_spec.rb.
RSpec.describe Inclamo::Marketplaces::Poll do
  include_context 'with a shop that is read'

  before { travel_to(Time.utc(2026, 12, 28, 10, 0, 0)) }

  describe 'an ordinary reading' do
    before { read_before }

    it 'files what is new, the dialog that waits longest first, and marks it as read' do
      market.write('101:8', 'Second', at: 10.seconds.ago)
      market.write('101:7', 'First', at: 30.seconds.ago)

      poll

      expect(given.map(&:second)).to eq([['First'], ['Second']])
      expect(filed(shop)).to contain_exactly('First', 'Second')
      expect(shop.threads.waiting).to be_empty
      expect(shop.reload).to have_attributes(last_success_at: Time.current, problem: nil)
    end

    it 'asks for no dialog in which nothing happened' do
      market.write('101:7')
      poll
      test_market.calls.clear

      poll(due_at: 1.minute.from_now)

      expect(calls.map(&:first)).to eq(%i[list list])
    end

    it 'goes on from the place it stopped, page by page' do
      market.page_size = 2
      5.times { |n| market.write("101:#{n}", "Text #{n}") }

      poll

      expect(calls(:list).select { |call| call.second == 'orders' }.map(&:third)).to eq(%w[0 2 4])
      expect(orders.reload).to have_attributes(cursor: '5', polled_at: Time.current)
      expect(filed(shop)).to match_array(Array.new(5) { |n| "Text #{n}" })
    end

    it 'reads the messages since the last one filed and an hour before, or a month back where there is no conversation' do
      market.write('101:7', 'First', at: 10.minutes.ago)
      poll
      market.write('101:7', 'Second')
      poll(due_at: 1.minute.from_now)

      expect(calls(:read).map(&:third)).to eq([10.minutes.ago - 30.days, 70.minutes.ago])
      expect(given.map(&:second)).to eq([['First'], %w[First Second]])
      expect(filed(shop)).to contain_exactly('First', 'Second')
    end

    it 'keeps what the dialog is about, who writes, and that it is closed' do
      subject_of_it = Inclamo::Marketplaces::Values::Subject.new(type: 'order', id: '900', title: 'Lamp', url: nil)
      market.write('101:7', subject: subject_of_it)
      market.close('101:7')

      poll

      expect(dialog('101:7')).to have_attributes(buyer_id: 'buyer-101:7', subject_type: 'order', subject_id: '900', subject_title: 'Lamp',
                                                 closed: true)
      expect(given.last.third).to eq('Pat Example')
    end

    it 'has a dialog wait on whose messages are not all filed' do
      market.write('101:7')
      allow(Inclamo::Marketplaces::Filing).to receive(:call).and_return(false)

      poll

      expect(dialog('101:7')).to be_waiting.and(have_attributes(failures: 1, read_after: 1.minute.from_now))
    end

    it 'has a dialog wait in which something was written while it was read' do
      market.write('101:7', 'First')
      market.meanwhile[[:read, '101:7']] = -> { dialog('101:7').update!(seen_marker: 'later') }

      poll

      expect(dialog('101:7')).to be_waiting.and(have_attributes(failures: 0, read_after: nil))
    end
  end

  it 'does not have a new message wait for the next try of what failed before' do
    read_before
    market.write('101:7', 'First')
    allow(Inclamo::Marketplaces::Filing).to receive(:call).and_return(false)
    2.times do
      poll
      travel(1.minute)
    end
    poll
    expect(Inclamo::Marketplaces::Filing).to have_received(:call).twice
    expect(dialog('101:7').read_after).to be_future

    travel(1.second)
    market.write('101:7', 'Second')
    poll

    expect(Inclamo::Marketplaces::Filing).to have_received(:call).exactly(3).times
  end

  describe 'a list that brings the messages' do
    before do
      market.in_lists = true
      read_before
      market.write('101:7', 'First')
      poll
      test_market.calls.clear
      travel(1.minute)
    end

    it 'needs no other call for a dialog that goes on' do
      market.write('101:7', 'Second')

      poll

      expect(calls.map(&:first)).to eq(%i[list list])
      expect(given.last).to eq(['101:7', ['Second'], 'Pat Example'])
      expect(filed(shop)).to contain_exactly('First', 'Second')
    end

    it 'brings them over several pages' do
      market.page_size = 1
      market.write('101:7', 'Second')
      market.meanwhile[[:list, 'orders']] = -> { market.write('101:8', 'Of another') }
      poll

      expect(filed(shop)).to contain_exactly('First', 'Second', 'Of another')
    end

    it 'has a dialog read that is new here, for what was said before' do
      market.write('101:8', 'Long ago', at: 3.days.ago)
      market.write('101:8', 'Good day')

      poll

      expect(calls(:read).map(&:second)).to eq(['101:8'])
      expect(given.last.second).to eq(['Long ago', 'Good day'])
    end

    it 'has a dialog read that was still waiting' do
      dialog('101:7').update!(seen_marker: 'not-filed')
      market.write('101:7', 'Second')

      poll

      expect(calls(:read).map(&:second)).to eq(['101:7'])
    end

    it 'files a message that is shown later than the one after it, whose marker the dialog keeps' do
      market.write('101:7', 'Before the first', at: 90.seconds.ago)
      allow(market).to receive(:page).and_wrap_original do |original, *place|
        page = original.call(*place)
        page.with(threads: page.threads.map { |one| one.with(marker: dialog('101:7').seen_marker) })
      end

      2.times do
        poll
        travel(1.minute)
        orders.update!(cursor: '1')
      end

      expect(filed(shop)).to contain_exactly('First', 'Before the first')
      expect(given.last.second).to eq(['Before the first'])
      expect(calls(:read)).to be_empty
    end

    it 'has a dialog read that went on while the shop was disconnected' do
      shop.update!(started_at: Time.current)
      travel(1.minute)
      market.write('101:7', 'After the gap')

      poll

      expect(calls(:read).map(&:second)).to eq(['101:7'])
    end
  end

  describe 'the first reading of a list' do
    it 'files nothing of the past, and keeps a dialog waiting that has a message since the shop was connected' do
      market.page_size = 2
      market.write('101:1', 'Last week', at: 7.days.ago)
      market.write('101:2', 'Just before', at: shop.started_at - 1.second)
      market.write('101:3', 'At that second', at: shop.started_at)
      market.write('101:4', 'Today', at: 1.hour.ago)

      poll

      expect(filed(shop)).to contain_exactly('At that second', 'Today')
      expect(calls(:read).map(&:second)).to eq(%w[101:3 101:4])
      expect(shop.threads.count).to eq(4)
      expect(shop.threads.waiting).to be_empty
      expect([orders, reviews].map { |feed| feed.reload.baseline_at }).to all(eq(Time.current))
    end

    it 'files the next message of a dialog of the past' do
      market.write('101:1', 'Last week', at: 7.days.ago)
      read_before
      market.write('101:1', 'Is it still there?')

      poll

      expect(filed(shop)).to include('Is it still there?')
      expect(given.last.second).to eq(['Last week', 'Is it still there?'])
    end

    it 'lasts until the last page, also when that comes in another reading' do
      market.page_size = 1
      market.write('101:1', 'Last week', at: 7.days.ago)
      market.write('101:2', 'Last week too', at: 6.days.ago)
      market.meanwhile[[:list, 'orders']] = -> { market.failures[[:list, 'orders']] = nil }
      stopped = Inclamo::Marketplaces::Listing.instance_method(:write!)
      pages = 0
      allow_any_instance_of(Inclamo::Marketplaces::Listing).to receive(:write!) do |listing| # rubocop:disable RSpec/AnyInstance
        stopped.bind_call(listing).tap { market.failures[[:list, 'orders']] = Inclamo::Marketplaces::Error::Timeout.new if (pages += 1) == 1 }
      end

      poll
      expect(orders.reload).to have_attributes(baseline_at: nil, cursor: '1')

      market.failures.clear
      poll(due_at: 1.minute.from_now)
      expect(orders.reload.baseline_at).to be_present
      expect(filed(shop)).to be_empty
      expect(shop.threads.waiting).to be_empty
    end

    it 'is one of each list' do
      reviews.update!(baseline_at: 1.day.ago, cursor: '0')
      market.write('101:1', 'Last week', at: 7.days.ago)
      market.write('101:2', 'An old review shown now', at: 7.days.ago, feed: 'reviews')

      poll

      expect(filed(shop)).to eq(['An old review shown now'])
    end
  end

  describe 'a dialog whose buyer was erased' do
    before do
      read_before
      market.write('101:7', 'What was erased')
      poll
      Inclamo::MarketplaceThread.forget!(shop.threads)
      Message.where(inbox_id: shop.inbox_id).delete_all
      travel(1.minute)
    end

    [false, true].each do |in_lists|
      it "is not filed again, and a later message is, alone#{' (messages in the list)' if in_lists}" do
        market.in_lists = in_lists
        orders.update!(cursor: '0')
        poll
        expect(filed(shop)).to be_empty
        expect(dialog('101:7')).to have_attributes(buyer_id: nil, conversation_id: nil)
        expect(dialog('101:7')).not_to be_waiting

        travel(1.minute)
        market.write('101:7', 'Good day again')
        poll
        expect(filed(shop)).to eq(['Good day again'])
        expect(given.last.second).to eq(['Good day again'])
        expect(dialog('101:7').buyer_id).to eq('buyer-101:7')
      end
    end

    it 'does not get the buyer back from a list that is read over again in other pages' do
      dialog('101:7').update!(seen_marker: 'of-a-later-page', read_marker: 'of-a-later-page')
      orders.update!(cursor: '0')

      poll

      expect(dialog('101:7')).to have_attributes(buyer_id: nil, seen_marker: 'of-a-later-page')
    end
  end

  it 'does not take a dialog for read that an earlier page showed going on' do
    read_before
    thread = create(:inclamo_marketplace_thread, connection: shop, external_id: '101:7', seen_marker: 'between', read_marker: '1')
    market.write('101:7', 'First')

    allow(Inclamo::Marketplaces::Filing).to receive(:call).and_return(false)
    poll

    expect(thread.reload).to be_waiting
  end

  describe 'one worker at a shop' do
    before { read_before }

    it 'lets a second one go away with nothing done' do
      market.write('101:7')
      market.meanwhile[[:list, 'orders']] = -> { poll }

      poll

      expect(calls(:list).size).to eq(2)
      expect(filed(shop).size).to eq(1)
    end

    it 'is over with the reading, whatever came of it, and does not end the lock of another' do
      market.meanwhile[[:list, 'orders']] = -> { raise NoMemoryError }
      expect { poll }.to raise_error(NoMemoryError)

      key = "inclamo:marketplace:poll:#{shop.id}"
      market.meanwhile[[:list, 'orders']] = -> { Redis::Alfred.set(key, 'another-worker') }
      poll(due_at: 1.minute.from_now)
      expect(calls(:list).map(&:second)).to eq(%w[orders orders reviews])
      expect(Redis::Alfred.get(key)).to eq('another-worker')
    end
  end

  it 'leaves out a list that was read since the job was queued' do
    read_before
    queued_at = Time.current
    travel(1.minute)
    orders.update!(polled_at: Time.current)

    poll(due_at: queued_at)

    expect(calls.map(&:second)).to eq(['reviews'])
  end

  it 'stops when its time is up, and is taken up again at once' do
    read_before
    shop.feeds.update_all(next_poll_at: 1.minute.from_now)
    3.times { |n| market.write("101:#{n}") }
    clock = 0
    allow_any_instance_of(described_class).to receive(:now) { clock += 7 } # rubocop:disable RSpec/AnyInstance

    poll

    expect(calls(:read).size).to eq(2)
    expect(shop.threads.waiting.count).to eq(1)
    expect(shop.threads.failing).to be_empty
    expect(shop.feeds.pluck(:next_poll_at)).to all(eq(Time.current))
  end
end
