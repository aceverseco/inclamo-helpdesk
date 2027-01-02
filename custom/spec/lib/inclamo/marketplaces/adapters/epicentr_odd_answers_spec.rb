# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_calls')
require Rails.root.join('custom/spec/support/epicentr_orders')

# What the adapter of Epicentr makes of answers its specification does not
# promise, of lists that change while they are read, and of readings that stop in
# their middle. No comment is lost or doubled for any of it, and nothing goes
# round for ever. Every number, name and token is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Epicentr do
  include_context 'with no marketplace calls counted'
  include EpicentrOrders

  let(:now) { Time.utc(2026, 12, 28, 12, 0, 0) }
  let(:connection) do
    build(:inclamo_marketplace_connection, platform: 'epicentr', credentials: { 'token' => 'mp_token-for-specs' }, started_at: now - 2.minutes)
  end
  let(:feed) { described_class.feeds(connection).first }
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:thread) { epicentr_thread }
  let(:written) { epicentr_orders.first[:comments] }

  before do
    travel_to(now)
    stub_epicentr
  end

  def adapter
    Inclamo::Marketplaces.adapter(connection, purpose: :poll)
  end

  def list(cursor)
    adapter.list(feed, cursor: cursor)
  end

  def reading(cursor = nil)
    pages = []
    loop do
      pages << list(pages.last&.cursor || cursor)
      return pages if pages.last.complete
      raise 'the list has no end' if pages.size > 50
    end
  end

  def orders(count, comments: [epicentr_comment('Good day', now - 2.days)], **)
    epicentr_orders.concat(Array.new(count) { |n| epicentr_order(n + 1, now - 1.hour - n.hours, comments: comments.dup, **) })
  end

  def shown(pages)
    Array(pages).flat_map(&:threads).map { |thread| thread.external_id[/\d+\z/].to_i }
  end

  # The page of a list behind a cursor is answered so, and every other as usual.
  def behind_a_cursor(answer)
    stub_request(:get, EpicentrOrders::ORDERS_URL).with(query: hash_including('cursor')).to_return(answer)
  end

  def read(since: now - 90.days)
    adapter.read(thread, since: since)
  end

  describe 'the end of the list of orders' do
    it 'is where Epicentr has no such page as it has just named' do
      epicentr_settings[:last_next] = :gone
      orders(150)

      readings = [reading]
      4.times { readings << reading(readings.last.last.cursor) }

      expect(shown(readings.first)).to eq((1..150).to_a)
      expect(readings.drop(1).map { |pages| [pages.size, shown(pages).size] }).to eq([[2, 150], [2, 100]] * 2)
    end

    it 'is where the last page names the first one again' do
      epicentr_settings[:last_next] = :first
      orders(250)

      first = reading

      expect(shown(first).uniq).to eq((1..250).to_a)
      expect(first.size).to be <= 4
      later = [first]
      4.times { later << reading(later.last.last.cursor) }
      expect(shown(later.drop(1).flatten).uniq).to match_array(1..250)
    end
  end

  # Of a page that Epicentr named it says something; of the first one it says
  # that nothing can be read.
  it 'does not take a refusal of the first page for an empty list' do
    { 400 => errors::Refused, 404 => errors::NotFound }.each do |status, error|
      cursor = reading.last.cursor
      stub_request(:get, EpicentrOrders::ORDERS_URL).with(query: hash_including({})).to_return(status: status, body: '{}')

      [nil, cursor].each { |from| expect { list(from) }.to raise_error(an_instance_of(error)) }
      stub_epicentr
    end
  end

  describe 'a first reading that stopped' do
    before { orders(250) }

    # The engine takes every order it is shown before the end for the shop's
    # past. One that is shown again would hide what was written meanwhile.
    it 'goes on behind what it has shown, also after Epicentr was away for a while' do
      first = list(nil)
      travel(40.minutes)

      rest = reading(first.cursor)

      expect(shown(first)).to eq((1..100).to_a)
      expect(shown(rest)).to eq((101..250).to_a)
    end

    it 'ends, right away, when its page is not known any more, and fails when that was only just named' do
      first = list(nil)
      [{ status: 400, body: '{}' }, { status: 404, body: '{}' }].each do |answer|
        travel_to(now + 40.minutes)
        behind_a_cursor(answer)
        ended = list(first.cursor)
        expect(ended).to have_attributes(threads: [], complete: true, problem: nil)
        stub_epicentr
        later = reading(ended.cursor)
        expect(shown(later + reading(later.last.cursor)).uniq).to match_array(1..250)
        travel_to(now)
      end

      behind_a_cursor(status: 400, body: '{}')
      expect { list(first.cursor) }.to raise_error(errors::Refused)
    end

    # What it has not shown counts as new later, and what it has shown is kept.
    { 'breaks' => [:Unavailable, { status: 500 }], 'makes no sense' => [:InvalidResponse, { status: 200, body: '<html>Sign in</html>' }],
      'does not come' => [:Timeout] }.each do |how, (error, answer)|
      it "ends without a page that #{how} for an hour, which then has its turn as one of the others" do
        first = list(nil)
        behind = stub_request(:get, EpicentrOrders::ORDERS_URL).with(query: hash_including('cursor'))
        answer ? behind.to_return(answer) : behind.to_timeout
        travel(1.hour)
        expect { list(first.cursor) }.to raise_error(an_instance_of(errors.const_get(error)))

        travel(1.second)
        ended = list(first.cursor)
        stub_epicentr

        expect(ended).to have_attributes(threads: [], complete: true, problem: 'no_answer')
        expect(shown(reading(ended.cursor)).each_slice(100).map(&:first)).to eq([1, 101])
      end
    end

    it 'does not end without its first page, however long that does not come' do
      cursor = described_class::Place.all.to_s
      epicentr_refuses(:broken)
      travel(2.hours)

      [nil, cursor].each { |from| expect { list(from) }.to raise_error(errors::Unavailable) }
    end

    it 'ends when nobody has come back to it for a day, without its page' do
      first = list(nil)
      travel(25.hours)

      expect { expect(list(first.cursor)).to have_attributes(threads: [], complete: true) }.not_to(change(epicentr_asked, :size))
    end

    it 'shows the same from the same cursor, however often' do
      cursor = list(nil).cursor

      twice = Array.new(2) { list(cursor) }

      expect(shown(twice.first)).to eq((101..200).to_a)
      expect(twice.map(&:threads).uniq.size).to eq(1)
    end
  end

  # Each try begins with the newest orders, so only the turn of the others waits.
  it 'gives up a page of the others that has failed for an hour' do
    orders(350)
    cursor = reading(reading.last.cursor).last.cursor
    page = JSON.parse(cursor)['page']
    stub_request(:get, EpicentrOrders::ORDERS_URL).with(query: hash_including('cursor' => page)).to_return(status: 500)
    tries = 0

    begin
      travel(11.minutes)
      tries += 1
      loop do
        step = list(cursor)
        cursor = step.cursor
        break if step.complete
      end
    rescue errors::Unavailable
      retry if tries < 10
    end

    expect(tries).to be_between(3, 7)
    expect(JSON.parse(cursor)).to include('step' => 'newest', 'page' => be_present)
  end

  describe 'an order' do
    def orders_answered(*items)
      stub_request(:get, EpicentrOrders::ORDERS_URL).with(query: hash_including({})).to_return(status: 200, body: { items: items }.to_json)
      list(nil).threads
    end

    let(:order) { epicentr_order(1, now - 1.day).except(:comments).merge(commentsCount: 2) }

    # One such row would keep the whole page from being written down.
    it 'has a name and a number the database takes, or is none' do
      odd = [{ id: "x\u0000" }, { id: 'a' * 300 }, { id: '../7' }, { id: 7 }, { id: '' }]

      threads = orders_answered(order, *odd.map { |change| order.merge(change) },
                                order.merge(id: epicentr_id(2), number: "10\u000000 #{'1' * 300}", companyId: { of: 'x' }),
                                order.merge(id: epicentr_id(3), number: 1_000_000_373, companyId: nil),
                                order.merge(id: epicentr_id(4), number: { a: 1 }))

      expect(threads.map(&:external_id)).to eq([1, 2, 3, 4].map { |number| epicentr_id(number) })
      expect(threads.map { |thread| thread.subject.id }).to match(['1000000001', match(/\A1000 1{250}\z/), '1000000373', epicentr_id(4)])
      expect(threads.map(&:account_id)).to eq([EpicentrOrders::COMPANY, nil, nil, EpicentrOrders::COMPANY])
    end

    it 'has a number of comments, however it is written' do
      counts = [2.0, '2', 0, -1, nil, true, [], 'many'].each_with_index.map { |count, n| order.merge(id: epicentr_id(n), commentsCount: count) }

      expect(orders_answered(*counts).map(&:marker)).to eq(%w[2 2])
    end

    it 'is looked into as well where Epicentr names times that cannot be' do
      threads = orders_answered(order.merge(createdAt: nil, updatedAt: '-0001-11-30T00:00:00+00:00'), order.merge(id: epicentr_id(2), createdAt: 7),
                                order.merge(id: epicentr_id(3), createdAt: '2026-13-45T99:00:00+00:00', updatedAt: { date: 'x' }))

      expect(threads.map(&:last_message_at)).to eq([now] * 3)
    end
  end

  # What limits the calls usually stands before Epicentr and answers with a page.
  it 'slows down when it is told to in a page, and keeps the time it was named' do
    stub_request(:any, EpicentrOrders::ANY_URL)
      .to_return(status: 429, body: '<html>Too Many Requests</html>', headers: { 'Content-Type' => 'text/html', 'Retry-After' => '40' })
    unit = Inclamo::Marketplaces::Values::Unit.new(kind: :text, text: 'Yes', files: [])

    [-> { list(nil) }, -> { read }, -> { adapter.deliver(thread, unit) }].each do |call|
      expect(&call).to raise_error(an_instance_of(errors::Throttled)) { |error|
        expect(error).to have_attributes(retry_after: 40, outcome_unknown?: false)
      }
    end
  end

  describe 'the comments of an order' do
    before { epicentr_orders << epicentr_order(1, now - 5.days) }

    def texts(count, from: now - 2.hours)
      Array.new(count) { |n| epicentr_comment("Text #{n}", from + n) }
    end

    # Runs the block once, when so many calls were answered.
    def after_calls(count)
      allow(self).to receive(:epicentr_answer).and_wrap_original do |original, request, &answer|
        original.call(request, &answer).tap { yield if epicentr_asked.size == count }
      end
    end

    it 'are given once each when there are a thousand of them' do
      written.concat(texts(1000))

      messages = read.messages

      expect(messages.map(&:text)).to eq(written.pluck(:content))
      expect(messages.map(&:external_id).uniq.size).to eq(1000)
      expect(epicentr_asked.size).to eq(11)
    end

    it 'are not one more or one less when the list moves where equal ones stand' do
      equal = Array.new(6) { epicentr_comment('Yes', now - 3.hours) }
      earlier = texts(40, from: now - 5.hours)
      [-> { written.unshift(epicentr_comment('Between', now)) }, -> { written.shift }].each do |change|
        epicentr_asked.clear
        written.replace((earlier + equal + texts(97)).reverse)
        after_calls(1, &change)

        expect { read }.to raise_error(an_instance_of(errors::Unavailable), /moved/)
      end
    end

    it 'come with one that is written at the end meanwhile' do
      written.concat(texts(120))
      after_calls(1) { written << epicentr_comment('Between', now) }

      expect(read.messages.map(&:text)).to eq(written.pluck(:content)).and(end_with('Between'))
    end

    it 'are asked for further where Epicentr counts more of them than it has shown' do
      epicentr_settings[:page] = 10
      written.concat(texts(35))
      expect(read.messages.size).to eq(35)

      # A count of what is not shown at all ends the reading too.
      stub_request(:get, EpicentrOrders::COMMENTS_URL).to_return do |request|
        query = Rack::Utils.parse_query(request.uri.query)
        { status: 200, body: { total: 1000, items: epicentr_told(epicentr_orders.first, query) }.to_json }
      end
      expect(read.messages.size).to eq(35)
      written.clear
      expect(read.messages).to eq([])
    end

    it 'have an end also where every page is the same one' do
      same = { total: 100, items: Array.new(100) { epicentr_comment('Yes', now) } }.to_json
      calls = stub_request(:get, EpicentrOrders::COMMENTS_URL).to_return(status: 200, body: same)

      expect { read }.to raise_error(errors::InvalidResponse, /no end/)
      expect(calls).to have_been_requested.times(20)
    end

    it 'come with one whose time cannot be read, whatever time is asked from, under the same name' do
      written.push(epicentr_comment('Long ago', now - 20.days), epicentr_comment('No time', now, createdAt: nil),
                   epicentr_comment('Zero time', now, createdAt: '-0001-11-30T00:00:00+00:00'), epicentr_comment('Now', now))

      all = read.messages
      latest = read(since: now - 1.hour).messages

      expect(all.map(&:text)).to eq(['Long ago', nil, nil, 'Now'])
      expect(all.map(&:unreadable)).to eq([false, true, true, false])
      expect(all.map(&:written_at)).to eq([now - 20.days, now - 20.days, now - 20.days, now])
      expect(latest.map(&:external_id)).to eq(all.last(3).map(&:external_id))
    end

    # In Ukraine the hour from three to four comes twice on that night.
    it 'keep their order over the hour that comes twice' do
      written.push(epicentr_comment('Second', now, createdAt: '2026-10-25T03:10:00+02:00'),
                   epicentr_comment('First', now, createdAt: '2026-10-25T03:50:00+03:00'),
                   epicentr_comment('Third', now, createdAt: '2026-10-25T01:20:00'))

      expect(read.messages.map { |message| [message.text, message.written_at] })
        .to eq([['First', Time.utc(2026, 10, 25, 0, 50)], ['Second', Time.utc(2026, 10, 25, 1, 10)], ['Third', Time.utc(2026, 10, 25, 1, 20)]])
    end

    it 'have authors the database takes, and none made of something else' do
      written.push(epicentr_comment('One', now - 3, userId: "4\u00002", firstName: "Ole\u0000na", lastName: 7),
                   epicentr_comment('Two', now - 2, userId: { id: 42 }, firstName: nil), epicentr_comment('Three', now - 1, userId: 'x' * 400))

      expect(read.messages.map { |message| [message.author_id, message.author_name] })
        .to eq([%w[42 Olena], [nil, 'Operator'], ['x' * 255, 'Olena Operator']])
    end

    it 'are in no inspection, and neither is a buyer' do
      comment = described_class::Comment.new(epicentr_comment('Call Pat', now).stringify_keys)
      order = described_class::Order.new(epicentr_order(1, now).deep_stringify_keys)

      expect([comment, order].flat_map { |one| [one.inspect, one.to_s] }).to all(satisfy { |words| !words.match?(/Pat|Olena|Example|1500/) })
    end
  end

  it "gives Epicentr's words for a refusal without what the database does not take" do
    stub_request(:post, %r{/v3/orders/}).to_return(status: 400, body: { message: "Not\u0000 now" }.to_json)
    unit = Inclamo::Marketplaces::Values::Unit.new(kind: :text, text: 'Yes', files: [])

    expect { adapter.deliver(thread, unit) }.to raise_error(errors::Refused) { |error| expect(error.reason).to eq('Not now') }
  end
end
