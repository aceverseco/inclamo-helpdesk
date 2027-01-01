# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_reading')

# What a reading does when the platform does not answer as it should, and when
# the shop is stopped meanwhile.
RSpec.describe Inclamo::Marketplaces::Poll do
  include_context 'with a shop that is read'

  let(:errors) { Inclamo::Marketplaces::Error }

  before do
    travel_to(Time.utc(2026, 12, 28, 10, 0, 20))
    read_before
    shop.feeds.update_all(next_poll_at: 1.minute.from_now)
  end

  # Seconds until a list is asked for again.
  def wait_of(feed)
    feed.reload.next_poll_at - Time.current
  end

  # As the database does that stops a statement: the record keeps what it was to take.
  def refuse_once(record)
    refused = false
    allow(record).to receive(:update!).and_wrap_original do |update, **given|
      next update.call(**given) if refused

      refused = true
      record.assign_attributes(given)
      raise ActiveRecord::QueryCanceled, 'statement timeout'
    end
  end

  describe 'a list that fails' do
    it 'waits longer each time, and the other one keeps its time' do
      market.failures[[:list, 'orders']] = errors::Unavailable.new('test answered 500')
      market.write('101:9', 'A review', feed: 'reviews')

      waits = Array.new(5) do
        poll
        travel(1.second)
        wait_of(orders) + 1
      end

      expect(waits).to match([be_between(108, 120), be_between(216, 240), be_between(432, 480), be_between(810, 900), be_between(810, 900)])
      expect(orders).to have_attributes(failures: 5, problem: 'no_answer')
      expect(reviews.reload).to have_attributes(failures: 0, problem: nil, next_poll_at: 55.seconds.from_now)
      expect(filed(shop)).to eq(['A review'])
      expect(shop.reload).to have_attributes(status: 'connected', problem: 'no_answer', problem_at: 5.seconds.ago)
    end

    it 'has its interval again after the first answer' do
      orders.update!(failures: 4, problem: 'no_answer')
      shop.note_troubles!

      poll

      expect(orders.reload).to have_attributes(failures: 0, problem: nil)
      expect(wait_of(orders)).to be_between(54, 66)
      expect(shop.reload).to have_attributes(problem: nil, problem_at: nil)
    end

    # Page#problem: the platform gives the list, and a part of it not for long.
    it 'may go on and have a trouble all the same: nothing waits for that, and it goes with the next whole page' do
      trouble = 'other'
      allow(market).to receive(:page).and_wrap_original do |original, feed, cursor|
        original.call(feed, cursor).with(problem: (trouble if feed == 'orders'))
      end
      market.write('101:7', 'Hello')
      # The reading has no time left when it comes to the dialog.
      market.meanwhile[[:list, 'reviews']] = -> { allow(Process).to receive(:clock_gettime).and_return(Float::MAX) }

      poll

      expect(orders.reload).to have_attributes(failures: 0, problem: 'other', next_poll_at: Time.current)
      expect(shop.reload).to have_attributes(status: 'connected', problem: 'other', problem_at: Time.current)
      allow(Process).to receive(:clock_gettime).and_call_original
      travel(1.minute)
      poll
      expect(filed(shop)).to eq(['Hello'])
      expect(orders.reload).to have_attributes(problem: 'other', problem_at: 1.minute.ago)
      trouble = nil
      travel(2.minutes)
      poll
      expect([orders.reload.problem, orders.problem_at, shop.reload.problem]).to eq([nil, nil, nil])
    end

    it 'keeps the place it was read to' do
      market.page_size = 1
      2.times { |n| market.write("101:#{n}", "Text #{n}") }
      market.meanwhile[[:list, 'orders']] = -> { market.meanwhile[[:read, '101:0']] = -> {} }
      poll
      place = orders.reload.cursor
      market.failures[[:list, 'orders']] = errors::Timeout.new('test did not answer')
      market.write('101:2', 'Text 2')

      travel(1.minute)
      poll
      expect(orders.reload.cursor).to eq(place)

      market.failures.clear
      travel(1.minute)
      poll
      expect(filed(shop)).to contain_exactly('Text 0', 'Text 1', 'Text 2')
    end

    %i[row shop].each do |record|
      it "has its page again where the database did not take it, the #{record} last" do
        market.write('101:1', 'Is it in stock?')
        place = orders.cursor
        allow(Inclamo::Marketplaces::Listing).to receive(:new).and_wrap_original do |new, connection, row, *more|
          refuse_once(record == :row ? row : connection) if row.key == 'orders'
          new.call(connection, row, *more)
        end

        poll
        expect(orders.reload).to have_attributes(cursor: place, failures: 1, problem: 'other')
        expect(shop.threads.where(external_id: '101:1')).to be_empty

        allow(Inclamo::Marketplaces::Listing).to receive(:new).and_call_original
        travel(3.minutes)
        poll
        expect(filed(shop)).to eq(['Is it in stock?'])
        expect(orders.reload).to have_attributes(failures: 0, problem: nil)
      end
    end

    it 'is asked for every quarter of an hour where a right is missing, from the first time on, and the key stays good' do
      market.failures[[:list, 'orders']] = errors::Forbidden.new('test answered 403')
      market.write('101:9', 'A review', feed: 'reviews')

      waits = Array.new(3) do
        poll
        travel(1.second)
        wait_of(orders) + 1
      end

      expect(waits).to all(be_between(810, 900))
      expect(orders.problem).to eq('right_missing')
      expect(reviews.reload).to have_attributes(failures: 0, problem: nil)
      expect(filed(shop)).to eq(['A review'])
      expect(shop.reload).to have_attributes(status: 'connected', problem: 'right_missing')
    end

    it 'costs itself only also when the fault is ours, and the log does not say what was written' do
      logged = []
      allow(Rails.logger).to receive(:warn) { |line| logged << line }
      market.meanwhile[[:list, 'orders']] = -> { raise 'Pat Example wrote: Is it in stock?' }
      market.write('101:9', 'A review', feed: 'reviews')

      poll

      expect(orders.reload.problem).to eq('other')
      expect(filed(shop)).to eq(['A review'])
      expect(logged.grep(/list orders/)).to contain_exactly(a_string_including('RuntimeError').and(satisfy { |line| line.exclude?('Pat') }))
    end
  end

  describe 'a platform that asks to slow down' do
    it 'is not asked again before the time it named, whatever comes from the queue' do
      market.failures[[:list, 'orders']] = errors::Throttled.new('test answered 429', retry_after: 3600)
      market.write('101:9', 'A review', feed: 'reviews')

      poll
      market.failures.clear
      travel(59.minutes)
      poll

      expect(calls.size).to eq(1)
      expect(shop.feeds.pluck(:next_poll_at)).to all(be_between(1.minute.from_now, 8.minutes.from_now))
      expect(orders.reload).to have_attributes(failures: 0, problem: nil)
      travel(61.seconds)
      poll
      expect(filed(shop)).to eq(['A review'])
    end

    it 'does not have the wait shortened by the settings of the tests' do
      market.failures[[:list, 'orders']] = errors::Throttled.new('test answered 429', retry_after: 600)

      with_modified_env(INCLAMO_E2E: '1', INCLAMO_MARKETPLACE_POLL_SECONDS: '2', INCLAMO_MARKETPLACE_WAIT_SECONDS: '3') do
        poll
        expect([orders, reviews].map { |feed| wait_of(feed) }).to all(be >= 600)
        travel(5.minutes)
        poll
      end

      expect(calls.size).to eq(1)
    end

    it 'has the dialog read next time, which is not to blame' do
      market.failures[[:read, '101:7']] = errors::Throttled.new('test answered 429')
      %w[101:7 101:8].each { |id| market.write(id, id) }

      poll

      expect(calls(:read).size).to eq(1)
      expect(shop.threads.waiting.count).to eq(2)
      expect(shop.threads.failing).to be_empty
      expect(shop.feeds.pluck(:next_poll_at)).to all(be_between(40.seconds.from_now, 1.minute.from_now))
    end

    it 'keeps a list waiting longer that has to' do
      reviews.update!(next_poll_at: 2.hours.from_now)
      market.failures[[:list, 'orders']] = errors::Throttled.new('test answered 429', retry_after: 600)

      poll

      expect(wait_of(reviews)).to eq(2.hours)
      expect(wait_of(orders)).to be_between(600, 660)
    end
  end

  it 'asks nothing for any shop from an address that was shut out' do
    other = create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'test')
    market.failures[[:list, 'orders']] = errors::EgressBlocked.new('test shut us out', retry_after: 1200)
    poll
    market.failures.clear

    poll(other)

    expect(calls.size).to eq(1)
    expect((shop.feeds + other.feeds).map { |feed| feed.reload.next_poll_at }).to all(be >= 1200.seconds.from_now)
    expect(shop.reload.problem).to be_nil
    with_modified_env(INCLAMO_MARKETPLACE_EGRESS: 'second-address') { poll(other, due_at: 1.minute.from_now) }
    expect(calls.size).to eq(3)
  end

  it 'leaves a fifth of the calls of a minute to the replies, and goes on in the next one' do
    allow(test_market).to receive(:requests_per_minute).and_return(5)
    4.times { |n| market.write("101:#{n}", "Text #{n}") }

    poll

    expect(calls.size).to eq(4)
    expect(shop.threads.waiting.count).to eq(2)
    expect(shop.threads.failing).to be_empty
    reply = Inclamo::Marketplaces::Budget.new(test_market, shop, :reply)
    expect { reply.spend! }.not_to raise_error
    travel_to(shop.feeds.maximum(:next_poll_at))
    poll
    expect(filed(shop).size).to eq(4)
  end

  describe 'a key that is no longer taken' do
    it 'stops everything until there is another one' do
      market.write('101:7')
      market.failures[[:read, '101:7']] = errors::Unauthorized.new('test answered 401')
      poll
      expect(shop.reload).to have_attributes(status: 'refused', problem: 'key_refused')
      test_market.calls.clear

      poll
      expect(calls).to be_empty

      market.failures.clear
      shop.update!(status: 'connected', problem: nil)
      poll(due_at: 1.minute.from_now)
      expect(filed(shop)).to eq(['Good day'])
    end

    it 'does not stop a shop that got another key while the old one was tried' do
      market.meanwhile[[:list, 'orders']] = lambda do
        Inclamo::MarketplaceConnection.find(shop.id).update!(credentials: { 'token' => 'another-key' })
        market.failures[[:list, 'orders']] = errors::Unauthorized.new('test answered 401')
      end

      poll

      expect(shop.reload).to have_attributes(status: 'connected', credentials: { 'token' => 'another-key' })
    end

    it 'does not count against a list what the old key met' do
      market.meanwhile[[:list, 'orders']] = lambda do
        Inclamo::MarketplaceConnection.find(shop.id).tap { |one| one.update!(credentials: { 'token' => 'another-key' }) }.make_feeds_due!
        market.failures[[:list, 'orders']] = errors::Forbidden.new('test answered 403')
      end

      poll

      expect(orders.reload).to have_attributes(failures: 0, problem: nil, next_poll_at: Time.current)
    end
  end

  # The old key may have been another shop's.
  it 'writes nothing of what a list has brought with a key that was replaced meanwhile, and reads it anew' do
    market.write('101:7')
    market.meanwhile[[:list, 'orders']] = lambda do
      Inclamo::MarketplaceConnection.find(shop.id).tap { |one| one.update!(credentials: { 'token' => 'another-key' }) }.make_feeds_due!
    end

    poll

    expect(shop.threads.count).to eq(0)
    expect(orders.reload).to have_attributes(cursor: '0', next_poll_at: Time.current)
    poll(due_at: 1.minute.from_now)
    expect(filed(shop)).to eq(['Good day'])
  end

  describe 'a shop that is stopped while it is read' do
    let(:stop) { -> { Inclamo::MarketplaceConnection.find(shop.id).disconnect! } }

    it 'gets nothing written of an answer that came later, and is asked nothing more' do
      market.write('101:7')
      market.meanwhile[[:list, 'orders']] = stop

      poll

      expect(calls.size).to eq(1)
      expect(shop.threads.count).to eq(0)
      expect(orders.reload.cursor).to eq('0')
      expect(filed(shop)).to be_empty
    end

    it 'is asked for no dialog after that' do
      %w[101:7 101:8].each { |id| market.write(id) }
      market.meanwhile[[:read, '101:7']] = stop

      poll

      expect(calls(:read).size).to eq(1)
      expect(filed(shop)).to be_empty
    end

    it 'may go with its inbox' do
      market.write('101:7')
      market.meanwhile[[:list, 'orders']] = -> { Inbox.find(shop.inbox_id).destroy! }

      expect { poll }.not_to raise_error
      expect([Inclamo::MarketplaceConnection.count, Inclamo::MarketplaceThread.count]).to eq([0, 0])
    end

    it 'gets nothing from an old answer when it was disconnected and connected anew' do
      market.write('101:7')
      market.meanwhile[[:list, 'orders']] = lambda do
        one = Inclamo::MarketplaceConnection.find(shop.id).disconnect!
        one.feeds.delete_all
        one.update!(status: 'connected', credentials: { 'token' => 'another-key' }, disconnected_at: nil, started_at: Time.current)
        one.make_feeds_due!
      end

      poll

      expect(shop.threads.count).to eq(0)
      expect(shop.reload.feeds.pluck(:cursor)).to all(be_nil)
    end
  end

  describe 'a dialog that fails' do
    before { %w[101:7 101:8].each { |id| market.write(id, id) } }

    it 'is one the platform does not show whole, when what it shows is known already' do
      poll
      market.short = true
      travel(1.minute)
      market.write('101:7', 'Shown')
      poll
      expect(dialog('101:7')).not_to be_waiting

      market.write('101:8', 'Not shown', at: 2.days.ago)
      travel(1.minute)
      poll

      expect(dialog('101:8')).to have_attributes(waiting?: true, failures: 1)
      expect(shop.reload.problem).to eq('dialog_unreadable')
    end

    it 'is one that does not show as many new messages as there are, and has filed what it shows' do
      poll
      market.short = 2
      travel(1.minute)
      market.write('101:7', 'Shown')
      2.times do
        poll
        expect(filed(shop)).to contain_exactly('101:7', '101:8', 'Shown')
        expect(dialog('101:7')).to be_waiting
        travel(5.minutes)
      end
      expect(shop.reload.problem).to eq('dialog_unreadable')

      market.write('101:7', 'Shown later', at: 5.minutes.ago)
      market.short = false
      poll

      expect(filed(shop)).to contain_exactly('101:7', '101:8', 'Shown', 'Shown later')
      expect(dialog('101:7')).to have_attributes(waiting?: false, failures: 0)
      expect(shop.reload.problem).to be_nil
    end

    it 'waits a minute, then five, then fifteen, and the others go on' do
      market.failures[[:read, '101:7']] = errors::InvalidResponse.new('test answered nonsense')
      waits = Array.new(4) do
        poll
        (dialog('101:7').read_after - Time.current).tap { |seconds| travel(seconds + 1) }.to_i
      end

      expect(waits).to eq([60, 300, 900, 900])
      expect(filed(shop)).to eq(['101:8'])
      expect(shop.reload.problem).to eq('dialog_unreadable')
      market.failures.clear
      poll
      expect(filed(shop)).to contain_exactly('101:7', '101:8')
      expect(shop.reload.problem).to be_nil
    end

    it 'is not asked for before its time' do
      market.failures[[:read, '101:7']] = errors::NotFound.new('test answered 404')
      poll
      test_market.calls.clear
      travel(50.seconds)

      poll

      expect(calls(:read)).to be_empty
    end

    it 'may fail in the filing, and what that left on its row is not kept' do
      allow(Inclamo::Marketplaces::Filing).to receive(:call).and_wrap_original do |_original, thread, **|
        thread.subject_title = 'half done'
        raise ActiveRecord::RecordNotUnique, 'Pat Example'
      end
      logged = []
      allow(Rails.logger).to receive(:warn) { |line| logged << line }

      poll

      expect(shop.threads.failing.pluck(:failures, :subject_title)).to eq([[1, nil], [1, nil]])
      expect(logged.join).to include('RecordNotUnique').and(satisfy { |lines| lines.exclude?('Pat') })
    end

    it 'is not to blame while the platform answers nothing at all' do
      poll_lists_only = -> { market.failures[:read] = errors::Timeout.new('test did not answer') }
      poll_lists_only.call
      dialog_rows = -> { shop.threads.order(:id).pluck(:failures) }
      poll
      expect(dialog_rows.call).to eq([1, 1])

      shop.threads.update_all(failures: 0, read_after: nil)
      market.failures[:list] = errors::Timeout.new('test did not answer')
      travel(1.minute)
      poll
      expect(dialog_rows.call).to eq([0, 0])
      expect(calls(:read).size).to eq(3)
    end
  end
end
