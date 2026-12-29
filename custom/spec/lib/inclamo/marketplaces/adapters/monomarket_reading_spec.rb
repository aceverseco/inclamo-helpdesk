# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/monomarket_requests')

# How the requests of monomarket's support are listed and read, and their files
# opened. Every number, name and text is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Monomarket do
  include MonomarketRequests

  let(:key) { 'monomarket-key-for-specs' }
  let(:connection) { build(:inclamo_marketplace_connection, platform: 'monomarket', credentials: { 'token' => key }, started_at: 1.day.ago) }
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:now) { Time.current.floor }

  around do |example|
    with_modified_env(INCLAMO_MARKETPLACE_MONOMARKET_URL: MonomarketRequests::ADDRESS, INCLAMO_E2E: nil) { example.run }
  end

  before do
    travel_to(Time.utc(2026, 12, 28, 10, 0))
    stub_monomarket
  end

  def adapter
    Inclamo::Marketplaces.adapter(connection, purpose: :poll)
  end

  def step(cursor)
    adapter.list(described_class.feeds(connection).first, cursor: cursor)
  end

  # A whole reading of the list from a cursor on: [the requests shown, the last cursor].
  def listing(cursor = nil)
    shown = []
    300.times do
      page = step(cursor)
      shown.concat(page.threads)
      return [shown, page.cursor] if page.complete

      cursor = page.cursor
    end
    raise 'the list has no end'
  end

  # A cursor after `count` readings.
  def after_readings(count)
    (1..count).reduce(nil) { |cursor, _| listing(cursor).last }
  end

  def ids(summaries)
    summaries.map(&:external_id)
  end

  def open_requests(count)
    tickets.concat(Array.new(count) { |n| ticket("r#{n}", messages: [message((n * 10) + 1, now - n.minutes)]) })
  end

  def ids_of_tickets
    tickets.pluck(:id)
  end

  def request(id)
    tickets.find { |one| one[:id] == id }
  end

  def close(id)
    request(id)[:status] = 'CLOSED'
  end

  describe '#list' do
    it 'gives a request as a dialog with the support, and nobody by name' do
      tickets << ticket('3415872', messages: [message(1, now - 60), message(2, now - 30)], title: 'Клієнт просить змінити адресу',
                                   context: { orderNumber: 'MA-1', merchantOrderNumber: 'S-7', productId: 'p1' })

      expect(listing.first.map(&:to_h)).to match(
        [{ site: nil, kind: 'support', external_id: '3415872', marker: '2', last_message_at: now - 30, account_id: nil, messages: nil,
           buyer: have_attributes(key: 'counterpart', name: nil, phone: nil, attributes: {}),
           subject: have_attributes(type: 'order', id: 'MA-1', title: 'Клієнт просить змінити адресу', url: nil) }]
      )
    end

    it 'names what the request is about: an order, a product, or the request itself' do
      about = { orderNumber: nil, merchantOrderNumber: nil, productId: nil }
      tickets.push(ticket('1', context: about.merge(merchantOrderNumber: 'S-7', productId: 'p1')), ticket('2', context: about.merge(productId: 'p1')),
                   ticket('3'), ticket('4', context: nil, title: nil))

      expect(listing.first.map { |one| one.subject.to_h.values_at(:type, :id, :title) })
        .to eq([['order', 'S-7', 'Замовлення 1'], ['product', 'p1', 'Замовлення 2'], ['ticket', '3', 'Замовлення 3'], ['ticket', '4', nil]])
    end

    it 'is one call for a shop without requests, and at every fifth reading one more for the closed ones' do
      after_readings(6)

      expect(asked.map { |one| one[:query]['status'] }).to eq(%w[OPEN CLOSED OPEN OPEN OPEN OPEN OPEN CLOSED])
      expect(asked.map { |one| one[:query]['limit'] }).to all(eq('100'))
    end

    it 'takes 100 requests in one page and 120 in two, the second by the cursor alone' do
      open_requests(100)
      expect(ids(listing(after_readings(1)).first)).to eq(ids_of_tickets)
      expect(calls).to eq([:list] * 3)

      open_requests(20).last(20).each_with_index { |one, n| one[:id] = "more#{n}" }
      asked.clear
      expect(ids(listing(after_readings(1)).first)).to match_array(ids_of_tickets)
      expect(asked.last[:query].keys).to eq(['cursor'])
      expect(asked.last(2).first[:query]).to eq('status' => 'OPEN', 'limit' => '100')
    end

    it 'shows a request without a last message at every reading, so that its messages are read' do
      tickets.push(ticket('1', createdAt: '2026-12-28T11:00:00+02:00'), ticket('2', createdAt: nil))

      first, cursor = listing
      expect(first.map(&:last_message_at)).to eq([Time.utc(2026, 12, 28, 9), now])
      expect(first.map(&:marker)).to all(be_present)

      travel(2.minutes)
      expect(listing(cursor).first.map(&:marker)).to all(be_present).and(satisfy { |markers| !markers.intersect?(first.map(&:marker)) })
    end

    it 'keeps the marker of a request nobody wrote into' do
      open_requests(3)
      first, cursor = listing
      travel(2.minutes)
      tickets.second[:messages] << message(12, now)

      second, = listing(cursor)

      expect(second.map(&:marker).zip(first.map(&:marker)).map { |new, old| new == old }).to eq([true, false, true])
    end

    it 'shows a request that was closed once more, as closed' do
      open_requests(3)
      _, cursor = listing
      close('r1')

      shown, cursor = listing(cursor)
      expect(shown.map { |one| [one.external_id, one.marker] }).to eq([%w[r0 1], %w[r2 21], %w[r1 closed:11]])

      asked.clear
      expect(ids(listing(cursor).first)).to eq(%w[r0 r2])
      expect(calls).to eq([:list])
    end

    it 'asks for each that is missing by itself, one call at a step' do
      open_requests(30)
      _, cursor = listing
      tickets.each { |one| one[:status] = 'CLOSED' }
      asked.clear

      page = step(cursor)
      expect([page.threads, page.complete, calls]).to eq([[], false, [:list]])
      page = step(page.cursor)
      expect([ids(page.threads), page.complete, calls]).to eq([['r0'], false, %i[list request]])
      expect(ids(listing(page.cursor).first)).to eq((1..29).map { |n| "r#{n}" })
      expect(calls.tally).to eq(list: 1, request: 30)
    end

    it 'finds a request that moved to a page that was already read' do
      open_requests(120)
      _, cursor = listing
      page = step(cursor)
      moved = tickets.delete_at(110)
      moved[:messages] << message(9999, now)
      tickets.unshift(moved)

      shown, = listing(page.cursor)

      expect(ids(page.threads) + ids(shown)).to include('r110')
      expect(shown.find { |one| one.external_id == 'r110' }.marker).to eq('9999')
    end

    it 'finds a request that moved back over the edge of a page when another was closed' do
      open_requests(120)
      _, cursor = listing
      page = step(cursor)
      close('r5')

      # r100 is now the last of the first page, which was read before.
      shown, cursor = listing(page.cursor)
      expect((ids(page.threads) + ids(shown)).tally).to include('r100' => 1, 'r5' => 1)
      expect(listing(cursor).first.last).to have_attributes(external_id: 'r5', marker: 'closed:51')
    end

    it 'finds a request that was opened and closed between two readings within five of them' do
      cursor = after_readings(2)
      tickets << ticket('short', status: 'CLOSED', messages: [message(1, now)])

      seen = Array.new(4) { listing(cursor).then { |shown, last| (cursor = last) && ids(shown) } }

      expect(seen.flatten).to eq(['short'])
    end

    # Whoever has its messages can tell how old they are: the request cannot.
    it 'names no time of a last message that has none, except at the first reading' do
      tickets.push(ticket('undated', messages: [message(1)]), ticket('bare', lastMessage: nil), ticket('timeless', createdAt: nil),
                   ticket('closed', status: 'CLOSED', messages: [message(2)], createdAt: '2026-11-01T10:00:00+02:00'))
      first, cursor = listing
      expect(first.to_h { |one| [one.external_id, one.last_message_at] })
        .to eq('undated' => now, 'bare' => now, 'timeless' => now, 'closed' => Time.utc(2026, 11, 1, 8))

      later = (1..5).flat_map { listing(cursor).then { |shown, last| (cursor = last) && shown } }

      expect(later.map(&:external_id).tally).to eq('undated' => 5, 'bare' => 5, 'timeless' => 5, 'closed' => 1)
      expect(later.map(&:last_message_at)).to all(be_nil)
    end

    # Each of them costs two calls more, and monomarket takes 60 of one in a minute.
    it 'has the requests without a last message read in turn when there are many' do
      tickets.concat(Array.new(250) { |n| ticket("b#{n}") })
      # The first reading does not know yet how many there are.
      shown, cursor = listing(after_readings(1))
      markers = shown.to_h { |one| [one.external_id, one.marker] }

      turns = Array.new(9) do
        shown, cursor = listing(cursor)
        changed = shown.reject { |one| markers[one.external_id] == one.marker }
        changed.each { |one| markers[one.external_id] = one.marker }.map(&:external_id)
      end

      expect(turns.flatten).to match_array(ids_of_tickets)
      expect(turns.map(&:size)).to all(be < 38 + 10)
    end

    it 'has as many of them as a minute allows read every time' do
      tickets.concat(Array.new(30) { |n| ticket("b#{n}") })
      first, cursor = listing(after_readings(1))

      expect(listing(cursor).first.map(&:marker).zip(first.map(&:marker))).to all(satisfy { |new, old| new != old })
    end

    # In the marker is the reading at which its turn came last, and so they can be
    # put in the order they were read in.
    it 'tells by their markers which of them was read longest ago, and nothing of the others' do
      tickets.concat(Array.new(40) { |n| ticket("b#{n}") })
      turns = lambda do |cursor|
        shown, = listing(cursor)
        shown.map { |one| described_class.turn_of(one.marker) }.tally
      end
      # Every second of them at each reading.
      expect(turns.call(after_readings(4))).to match(4 => be_between(10, 30), 3 => be_between(10, 30))
      expect(turns.call(after_readings(5))).to match(5 => be_between(10, 30), 4 => be_between(10, 30))

      expect([nil, '42', '?', '?x1', 'closed:7', "?#{'a1' * 16}"].map { |marker| described_class.turn_of(marker) }).to all(be_nil)
    end

    describe 'the closed ones' do
      # As many that were opened and closed since the last look, the newest first.
      def closed_requests(count, name = 'c')
        tickets.unshift(*Array.new(count) { |n| ticket("#{name}#{n}", status: 'CLOSED', messages: [message((n * 10) + 1, now - (n * 10))]) })
      end

      it 'are read as far back as the last look at them, after an outage too' do
        before = Time.current
        tickets.push(*Array.new(250) { |n| ticket("old#{n}", status: 'CLOSED', messages: [message(n, before - 10.minutes - n)]) })
        shown, = listing
        expect(ids(shown)).to eq(ids_of_tickets)
        cursor = after_readings(5)
        travel(3.hours)
        closed_requests(130)
        asked.clear

        shown, cursor = listing(cursor)
        expect(ids(shown)).to include(*Array.new(130) { |n| "c#{n}" })
        expect(asked.map { |one| one[:query]['status'] }).to eq(['OPEN', 'CLOSED', nil])

        # The next look ends where this one began.
        travel(10.minutes)
        asked.clear
        (1..5).reduce(cursor) { |place, _| listing(place).last }
        expect(asked.map { |one| one[:query]['status'] }).to eq(%w[OPEN OPEN OPEN OPEN OPEN CLOSED])
      end

      it 'are looked at again from the same place when a look was broken off' do
        cursor = after_readings(5)
        travel(3.hours)
        closed_requests(130)
        page = 2.times.reduce(cursor) { |place, _| step(place).cursor }
        travel(3.minutes)

        shown, cursor = listing(page)

        expect(ids(shown)).to match_array(Array.new(130) { |n| "c#{n}" })
        # None of them is taken for an open one that is missing.
        asked.clear
        listing(cursor)
        expect(calls).to eq([:list])
      end

      it 'end where the pages lead in a circle, or tell no time' do
        closed_requests(2)
        rows = tickets.map { |one| row_of(one) }
        page = ->(items) { { status: 200, body: { items: items, next: 'a' }.to_json } }

        next_answers[:list].push({ status: 200, body: '{"items":[]}' }, *[page.call(rows)] * 9)
        expect(ids(listing.first).uniq).to eq(%w[c0 c1])
        expect(calls.size).to eq(4)

        asked.clear
        next_answers[:list].replace([{ status: 200, body: '{"items":[]}' }, page.call([{ id: '1', status: 'CLOSED' }])])
        expect(ids(listing.first)).to eq(['1'])
      end
    end

    it 'leaves out closed requests that ended before the shop was connected, and none that does not say when' do
      tickets.push(ticket('new', status: 'CLOSED', createdAt: '2026-11-01T10:00:00+02:00', messages: [message(1, now - 1.hour)]),
                   ticket('old', status: 'CLOSED', createdAt: '2026-11-01T10:00:00+02:00', messages: [message(2, now - 2.days)]),
                   ticket('older', status: 'CLOSED', createdAt: '2026-11-01T10:00:00+02:00'),
                   ticket('undated', status: 'CLOSED', createdAt: nil, messages: [message(3)]))

      shown, = listing

      expect(ids(shown)).to eq(%w[new undated])
      # Not one to wait for an answer: nothing tells it is of today.
      expect(shown.last.last_message_at).to be_nil
    end

    it 'goes on with the second page after monomarket held it back' do
      open_requests(120)
      cursor = after_readings(1)
      page = step(cursor)
      next_answers[:list] << problem(429, headers: { 'Retry-After' => '20' })

      expect { step(page.cursor) }.to raise_error(errors::Throttled) { |error| expect(error.retry_after).to eq(20) }

      travel(20.seconds)
      asked.clear
      rest, = listing(page.cursor)
      expect(ids(page.threads) + ids(rest)).to eq(ids_of_tickets)
      expect(calls).to eq([:list])
    end

    it 'forgets a request that is no longer among those of the shop' do
      open_requests(2)
      _, cursor = listing
      tickets.pop
      next_answers[:request] << problem(404)

      shown, cursor = listing(cursor)
      expect(ids(shown)).to eq(['r0'])

      asked.clear
      listing(cursor)
      expect(calls).to eq([:list])
    end

    it 'asks again at the next reading for a request monomarket could not give, and holds up no other' do
      [problem(500), problem(400), { status: 200, body: '<html>' }, { status: 200, body: '{}' }].each do |answer|
        tickets.clear
        open_requests(3)
        _, cursor = listing
        close('r0')
        close('r1')
        next_answers[:request] << answer

        shown, cursor = listing(cursor)
        expect(ids(shown)).to eq(%w[r2 r1]), answer.inspect
        expect(ids(listing(cursor).first)).to eq(%w[r2 r0]), answer.inspect
      end
    end

    it 'stops where the trouble is not with one request' do
      open_requests(2)
      _, cursor = listing
      close('r0')
      page = step(cursor)

      { problem(401) => errors::Unauthorized, problem(403) => errors::Forbidden, problem(429) => errors::Throttled,
        Net::ReadTimeout => errors::Timeout }.each do |answer, error|
        next_answers[:request] << answer
        expect { step(page.cursor) }.to raise_error(error)
      end
      expect(ids(listing(page.cursor).first)).to eq(['r0'])
    end

    it 'begins anew when a reading was broken off two minutes ago, and still finds what is missing' do
      open_requests(120)
      _, cursor = listing
      page = step(cursor)
      close('r3')
      travel(2.minutes)
      asked.clear

      shown, = listing(page.cursor)

      expect(asked.first[:query]).to include('status' => 'OPEN')
      expect(ids(shown)).to match_array(ids_of_tickets)
      expect(shown.find { |one| one.external_id == 'r3' }.marker).to eq('closed:31')
    end

    it 'gets over a cursor monomarket does not take any more' do
      open_requests(120)
      page = step(after_readings(1))
      next_answers[:list] << problem(400, 'Невалідний курсор.')
      expect { step(page.cursor) }.to raise_error(errors::Refused)

      travel(121.seconds)
      expect(ids(listing(page.cursor).first)).to match_array(ids_of_tickets)
    end

    it 'begins with the first page for a cursor that is none of ours' do
      open_requests(1)

      ['', 'null', '[]', 'cursor', '{"readings":"x","open":null}'].each { |cursor| expect(ids(listing(cursor).first)).to eq(['r0']), cursor }
    end

    it 'finds a closing also when the reading that first saw the request was broken off' do
      open_requests(120)
      cursor = after_readings(1)
      tickets.unshift(ticket('new', messages: [message(9999, now)]))
      page = step(cursor)
      expect(ids(page.threads)).to include('new')
      close('new')
      travel(2.minutes)

      expect(listing(page.cursor).first.last).to have_attributes(external_id: 'new', marker: 'closed:9999')
    end

    it 'goes past an empty page in the middle, and ends where the pages lead in a circle' do
      open_requests(3)
      cursor = after_readings(1)
      answers = lambda do |*pages|
        next_answers[:list].replace(pages.map { |rows, after| { status: 200, body: { items: rows, self: 'a', next: after }.compact.to_json } })
      end
      rows = tickets.map { |one| row_of(one) }

      answers.call([[], 'b'], [rows.first(1), 'c'], [[], 'd'], [rows.last(2), nil])
      asked.clear
      expect(ids(listing(cursor).first)).to eq(%w[r0 r1 r2])
      expect(calls).to eq([:list] * 4)

      answers.call(*[[rows, 'a']] * 9)
      asked.clear
      expect(ids(listing(cursor).first).uniq).to eq(%w[r0 r1 r2])
      expect(calls).to eq([:list] * 3)
    end

    it 'takes 1,000 requests, whatever size of a page monomarket has' do
      open_requests(1000)
      expect(ids(listing(after_readings(1)).first)).to eq(ids_of_tickets)
      expect(calls.size).to eq(21)

      tickets.pop(900)
      seven = ->(original, query, &rows) { original.call(query.merge('limit' => '7'), &rows) }
      allow(self).to receive(:page_of).and_wrap_original(&seven)
      expect(ids(listing(after_readings(1)).first)).to eq(ids_of_tickets)
    end

    it 'gives the same for the same cursor, wherever a reading stands' do
      open_requests(120)
      cursor = after_readings(5)
      close('r0')
      close('r1')
      places = 0
      loop do
        first, second = Array.new(2) { step(cursor) }
        expect(second).to have_attributes(threads: first.threads, cursor: first.cursor, complete: first.complete)
        places += 1
        break if first.complete

        cursor = first.cursor
      end
      # Two pages, two that are missing, and the closed ones.
      expect(places).to eq(5)
    end

    # What happens in a shop between two calls: somebody writes into a request, a
    # new one is opened, one is closed or opened again.
    def something_happens(chance, shown)
      open, closed = tickets.select { |one| shown.key?(one[:id]) }.partition { |one| one[:status] == 'OPEN' }
      what = chance.rand(5)
      return open.sample(random: chance)&.store(:status, 'CLOSED') if what == 1

      number = tickets.sum { |one| one[:messages].size } + 1
      one = (open + closed.first(1)).sample(random: chance) unless what.zero?
      one = one ? tickets.delete(one) : ticket("n#{number}")
      tickets.unshift(one.merge(status: 'OPEN', messages: one[:messages] + [message(number, now)]))
    end

    it 'has shown how each request ended, whatever happened between its calls and wherever readings were cut' do
      stub_const("#{described_class}::PAGE", 5)
      10.times do |seed|
        chance = Random.new(seed)
        tickets.replace(Array.new(17) { |n| ticket("r#{n}", messages: [message(n + 1, now)]) })
        shown = {}
        cursor = nil
        120.times do
          something_happens(chance, shown)
          page = step(cursor)
          # A process that stops here has kept neither the cursor nor what was shown.
          next if chance.rand(8).zero?

          page.threads.each { |one| shown[one.external_id] = one.marker }
          cursor = page.cursor
          travel(chance.rand(12).zero? ? 3.minutes : 1.second)
        end
        2.times { listing(cursor).then { |threads, last| (cursor = last) && threads.each { |one| shown[one.external_id] = one.marker } } }

        ends = tickets.to_h { |one| [one[:id], "#{'closed:' if one[:status] == 'CLOSED'}#{one[:messages].last[:id]}"] }
        expect(shown).to eq(ends), "seed #{seed}"
      end
    end

    it 'shows a request at every reading when its last message has no number' do
      [{}, { text: 'Good day' }, { id: nil, sender: 'SUPPORT', text: 'Good day', createdAt: nil }].each do |last|
        tickets.replace([ticket('1', lastMessage: last)])
        first, cursor = listing
        travel(2.minutes)

        expect(listing(cursor).first.map(&:marker)).not_to eq(first.map(&:marker)), last.inspect
      end
    end

    it 'takes odd values for none' do
      odd = [nil, 5, 1.5, true, {}, [], ['a'], '', " \u0000 ", '<html>', "\u{1F600}"]
      odd.each do |value|
        tickets.replace([ticket('1', title: value, status: value, initiator: value, context: value, createdAt: value, lastMessage: value),
                         ticket('2', context: { orderNumber: value, merchantOrderNumber: value, productId: value },
                                     lastMessage: { id: value, sender: value, text: value, createdAt: value })])
        next_answers[:list] << { status: 200, body: { items: tickets.map { |one| one.except(:messages) } }.to_json }

        page = step(nil)

        expect(ids(page.threads)).to eq(%w[1 2]), value.inspect
        expect(page.threads.map(&:marker)).to all(be_a(String).and(be_present))
        expect(page.threads.flat_map { |one| one.subject.to_h.values }).to all(be_nil.or(be_a(String).and(be_present)))
      end
    end

    it 'passes over a row that names no request' do
      rows = [nil, 'a', {}, { id: nil }, { id: {} }, { id: 5, status: 'OPEN', lastMessage: 'a', context: [] }]
      next_answers[:list] << { status: 200, body: { items: rows }.to_json }

      expect(ids(step(nil).threads)).to eq(['5'])
    end
  end

  describe '#read' do
    # `read_to` is the marker the request was read to before.
    def read(id = '1', since: now - 1.day, read_to: nil)
      adapter.read(Struct.new(:site, :kind, :external_id, :closed, :read_marker).new('', 'support', id, false, read_to), since: since)
    end

    def texts(**)
      read(**).messages.map(&:text)
    end

    it 'gives the messages oldest first, in whatever order monomarket does' do
      written = Array.new(6) { |n| message(n, now - 60 + n) }

      [written, written.reverse, written.values_at(3, 0, 5, 1, 4, 2)].each do |order|
        tickets.replace([ticket('1', messages: order)])
        expect(texts).to eq((0..5).map { |n| "Text #{n}" })
      end
    end

    it 'keeps the order of the answer for messages of one second, turned round where the newest come first' do
      written = [message(9, now - 50), message(4, now - 40), message(7, now - 40), message(2, now - 40), message(1, now - 30)]

      [written, written.reverse].each do |order|
        tickets.replace([ticket('1', messages: order)])
        expect(read.messages.map(&:external_id)).to eq(%w[9 4 7 2 1])
      end
    end

    it 'tells by the ids which end of the answer is the newest where the times do not' do
      [[1, 2, 3], [3, 2, 1]].each do |order|
        tickets.replace([ticket('1', messages: order.map { |id| message(id, now - 30) })])
        expect(read.messages.map(&:external_id)).to eq(%w[1 2 3])
      end
      tickets.replace([ticket('1', messages: %w[c b a].map { |id| message(id, now - 30) }, lastMessage: nil)])
      expect(read.messages.map(&:external_id)).to eq(%w[c b a])
    end

    describe 'a message without a time' do
      def times(**)
        read(**).messages.map { |one| [one.external_id, one.written_at] }
      end

      let(:written) { [message(1), message(2, now - 50), message(3), message(4, now - 40), message(5)] }

      it 'that is new has the time of the next one, or is of now, and none is left out of a reading' do
        [written, written.reverse].each do |order|
          tickets.replace([ticket('1', messages: order)])

          expect(times).to eq([['1', now - 50], ['2', now - 50], ['3', now - 40], ['4', now - 40], ['5', now]])
          expect(read(since: now - 40).messages.map(&:external_id)).to eq(%w[1 3 4 5])
          expect(read.messages.map(&:undated)).to eq([true, false, true, false, true])
        end
      end

      it 'that was read before is as old as the one before it' do
        [written, written.reverse].each do |order|
          tickets.replace([ticket('1', messages: order, createdAt: (now - 1.hour).iso8601)])

          expect(times(read_to: '5')).to eq([['1', now - 50], ['2', now - 50], ['3', now - 50], ['4', now - 40], ['5', now - 40]])
          expect(times(read_to: 'closed:3')).to eq([['1', now - 50], ['2', now - 50], ['3', now - 50], ['4', now - 40], ['5', now]])
          expect(times(read_to: '1')).to eq([['1', now - 1.hour], ['2', now - 50], ['3', now - 40], ['4', now - 40], ['5', now]])
        end
      end

      it 'has the time of the request where no message has one, unless it is new' do
        tickets << ticket('1', messages: [message(1), message(2), message(3)], createdAt: (now - 1.hour).iso8601)

        expect(times(read_to: '2')).to eq([['1', now - 1.hour], ['2', now - 1.hour], ['3', now]])
        expect([nil, '?17', 'closed:', 'gone'].map { |marker| times(read_to: marker).map(&:last).uniq }).to all(eq([now]))
        tickets.first[:createdAt] = nil
        expect(times(read_to: '2').map(&:last)).to all(eq(now))
      end

      it 'is new at either end of the answer, by where the last message of the request stands' do
        [%w[c b a], %w[a b c]].each do |order|
          tickets.replace([ticket('1', messages: order.map { |id| message(id) }, lastMessage: { id: 'c', sender: 'SUPPORT', text: 'Text c' },
                                       createdAt: (now - 1.hour).iso8601)])

          expect(times(read_to: 'b')).to eq([['a', now - 1.hour], ['b', now - 1.hour], ['c', now]])
        end
      end

      it 'is taken for a new one in an answer without any order' do
        tickets << ticket('1', messages: [message(4, now - 20), message(1, now - 50), message(3), message(2, now - 40)])

        expect(times(read_to: '4').last).to eq(['3', now])
      end
    end

    it 'keeps the order in the night the clocks of Kyiv go back, and in the one they go on' do
      travel_to(Time.utc(2026, 10, 25, 12))
      # 03:30 comes twice, and 03:10 of the second time is after 03:50 of the first.
      times = %w[2026-10-25T03:30:00+03:00 2026-10-25T03:50:00+03:00 2026-10-25T03:10:00+02:00 2026-10-25T03:30:00+02:00]
      tickets << ticket('1', messages: times.each_with_index.map { |time, n| message(n, createdAt: time) }.values_at(2, 0, 3, 1))
      expect(read.messages.map(&:external_id)).to eq(%w[0 1 2 3])
      expect(read(since: Time.utc(2026, 10, 25, 1, 10)).messages.map(&:external_id)).to eq(%w[2 3])

      travel_to(Time.utc(2027, 3, 28, 12))
      times = %w[2027-03-28T02:59:59+02:00 2027-03-28T04:00:00+03:00]
      tickets.replace([ticket('1', messages: times.each_with_index.map { |time, n| message(n, createdAt: time) })])
      expect(read.messages.map(&:written_at)).to eq([Time.utc(2027, 3, 28, 0, 59, 59), Time.utc(2027, 3, 28, 1)])
    end

    it 'takes a time that says no zone, or is none, for a missing one, and leaves its message out of no reading' do
      ['0001-01-01T00:00:00Z', '1970-01-01T00:00:00Z', '2026-12-28T11:00:00', '2026-12-28', 'yesterday', '', 1_798_452_000, {}].each do |time|
        tickets.replace([ticket('1', messages: [message(1, now - 50), message(2, createdAt: time), message(3, now - 40)])])

        expect(read(since: now - 1.hour).messages.map { |one| [one.external_id, one.written_at] })
          .to eq([['1', now - 50], ['2', now - 40], ['3', now - 40]]), time.inspect
      end
    end

    it 'reads 130 messages over two pages, each once' do
      tickets << ticket('1', messages: Array.new(130) { |n| message(n, now - 1.hour + n) })

      expect(texts).to eq((0..129).map { |n| "Text #{n}" })
      expect(asked.map { |one| [one[:call], one[:query].keys] }).to eq([[:request, []], [:messages, ['limit']], [:messages, ['cursor']]])
    end

    it 'reads 1,000 messages, and goes past an empty page among them' do
      written = Array.new(1000) { |n| message(n, now - 2.hours + n) }
      tickets << ticket('1', messages: written)
      expect(texts).to eq((0..999).map { |n| "Text #{n}" })
      expect(calls.tally).to eq(request: 1, messages: 10)

      pages = [[written.first(2), 'b'], [[], 'c'], [written[2, 1], 'd'], [written[2, 1], 'd'], [written[2, 1], 'd'], [written[2, 1], 'd']]
      next_answers[:messages].replace(pages.map { |rows, after| { status: 200, body: { items: rows, next: after }.to_json } })
      tickets.first[:messages] = written.first(3)
      asked.clear
      expect(texts).to eq(['Text 0', 'Text 1', 'Text 2'])
      expect(calls.tally).to eq(request: 1, messages: 5)
    end

    it 'gives what was written since a time, that second included' do
      tickets << ticket('1', messages: [message(1, now - 61), message(2, now - 60), message(3, now - 59)])

      expect(texts(since: now - 60 + 0.7)).to eq(['Text 2', 'Text 3'])
    end

    it 'tells the support from the shop, and names who wrote where monomarket does' do
      tickets << ticket('1', messages: [message(1, now - 50, authorName: 'Підтримка мономаркету'),
                                        message(2, now - 40, sender: 'MERCHANT', authorName: 'Seller API'),
                                        message(3, now - 30, sender: 'MERCHANT', authorName: 'Олена Тестова'),
                                        message(4, now - 20, authorName: nil), message(5, now - 10, sender: 'ROBOT')])

      messages = read.messages

      expect(messages.map { |one| [one.author, one.author_name] })
        .to eq([[:platform, 'Підтримка мономаркету'], [:shop, 'Seller API'], [:shop, 'Олена Тестова'], [:platform, nil],
                [:system, 'Підтримка мономаркету']])
      expect(messages.last).to have_attributes(text: 'Text 5', unreadable: false)
    end

    it 'keeps the lines of a text, and gives a message of files alone' do
      files = [{ url: 'https://files.example/a/%D0%B0%D0%BA%D1%82.pdf?sign=1', filename: nil, contentType: nil },
               { url: 'https://files.example/b', filename: 'lamp.webp', contentType: 'image/webp' },
               { url: 'https://files.example/', filename: nil, contentType: nil }, { url: nil, filename: nil, contentType: nil },
               { url: 'https://files.example/акт 2.pdf', filename: nil, contentType: nil }]
      tickets << ticket('1', messages: [message(1, now - 50, text: "Good day\n\n- one\u0000"), message(2, now - 40, text: '', attachments: files)])

      expect(read.messages.map(&:text)).to eq(["Good day\n\n- one", nil])
      expect(read.messages.last.files.map(&:to_h)).to eq(
        [{ name: 'акт.pdf', content_type: nil, size: nil, ref: 'https://files.example/a/%D0%B0%D0%BA%D1%82.pdf?sign=1' },
         { name: 'lamp.webp', content_type: 'image/webp', size: nil, ref: 'https://files.example/b' },
         { name: 'file', content_type: nil, size: nil, ref: 'https://files.example/' }, { name: 'file', content_type: nil, size: nil, ref: nil },
         { name: 'акт 2.pdf', content_type: nil, size: nil, ref: 'https://files.example/%D0%B0%D0%BA%D1%82%202.pdf' }]
      )
    end

    it 'gives a message of another form as one that could not be read, always the same, and those around it whole' do
      broken = [message(2, now - 50, text: { a: 1 }), message(3, now - 40, sender: nil), message(4, now - 30, attachments: 'none'),
                message(5, now - 20).except(:id)]
      tickets << ticket('1', messages: [message(1, now - 60), *broken, message(6, now - 10)])

      first, second = Array.new(2) { read.messages }

      expect(first.map(&:unreadable)).to eq([false, true, true, true, true, false])
      expect(first.select(&:unreadable).map { |one| [one.author, one.text, one.files] }.uniq).to eq([[:system, nil, []]])
      expect(first.map(&:external_id)).to eq(second.map(&:external_id)).and(eq(first.map(&:external_id).uniq))
    end

    it 'asks to come again for the last message the request names when its pages do not show it yet' do
      # The request has it in short, without its files: they would never come.
      tickets << ticket('1', messages: [message(1, now - 60)], lastMessage: message(2, now - 10).slice(:id, :sender, :text, :createdAt))

      expect(read.messages.map { |one| [one.external_id, one.unreadable, one.text, one.written_at] })
        .to eq([['1', false, 'Text 1', now - 60], ['2', true, nil, now - 10]])

      tickets.first[:messages] << message(2, now - 10, attachments: [{ url: 'https://files.example/a.pdf', filename: nil, contentType: nil }])
      expect(read.messages.last).to have_attributes(external_id: '2', unreadable: false, text: 'Text 2', files: have_attributes(size: 1))
    end

    it 'says of that one whose it is, where the request names a side we know' do
      ['MERCHANT', 'SUPPORT', 'ROBOT', nil].zip(%i[shop platform system system]).each do |sender, author|
        tickets.replace([ticket('1', messages: [message(1, now - 60)], lastMessage: { id: '2', sender: sender, text: 'Text 2', createdAt: nil })])

        expect(read.messages.last).to have_attributes(external_id: '2', author: author, unreadable: true, from_shop?: false), sender.inspect
      end
    end

    it 'does not add a last message that has no number' do
      [{}, { id: nil, sender: 'SUPPORT', text: 'Text 1', createdAt: nil }].each do |last|
        tickets.replace([ticket('1', messages: [message(1, now - 60)], lastMessage: last)])

        expect(read.messages.map(&:external_id)).to eq(['1'])
      end
    end

    it 'takes no answer about another request for this one' do
      tickets << ticket('1', messages: [message(1, now - 60)])
      next_answers[:request] << { status: 200, body: row_of(ticket('2', messages: [message(7, now)])).to_json }

      expect { read }.to raise_error(errors::InvalidResponse)
    end

    it 'reads a text with half an emoji, in the list and in the request' do
      tickets << ticket('1', title: 'cut-here', messages: [message(1, now - 60, text: 'cut-here')])
      request = row_of(tickets.first)
      ['\\ud83d', '\\ude00', '\\ud83d\\ud83d\\ude00'].each do |half|
        { list: { items: [request] }, request: request, messages: { items: tickets.first[:messages] } }.each do |call, body|
          next_answers[call] << { status: 200, body: body.to_json.gsub('cut-here', "Hi #{half}") }
        end
      end

      shown = Array.new(3) { [step(nil).threads.first.subject.title, read.messages.first.text] }

      expect(shown).to eq([["Hi \uFFFD"] * 2, ["Hi \uFFFD"] * 2, ["Hi \uFFFD\u{1F600}"] * 2])
    end

    it 'ends a closed request with one line that says so, under the name of this closing' do
      tickets << ticket('1', status: 'CLOSED', messages: [message(1, now - 60), message(2, now - 30)])
      travel_to(now + 0.7, with_usec: true)

      reading = read

      expect(reading.closed).to be(true)
      expect(reading.messages.last.to_h).to include(external_id: 'closed:2', author: :system, text: nil, written_at: now, files: [],
                                                    label: 'inclamo.marketplaces.platforms.monomarket.closed', unreadable: false)
      expect(listing.first.last.marker).to eq('closed:2')
      expect(%i[en uk].map { |language| I18n.exists?(reading.messages.last.label, language) }).to eq([true, true])
    end

    it 'keeps the name of a closing when nothing was written since, also where the request does not name its last message' do
      tickets << ticket('1', status: 'CLOSED', lastMessage: nil, messages: [message(1, now - 60), message(2, now - 30)])

      expect([now - 1.hour, now - 10].map { |since| read(since: since).messages.last.external_id }).to eq(%w[closed:2 closed:2])
    end

    it 'has a closing line of its own for a request that was opened again and closed again' do
      tickets << ticket('1', status: 'CLOSED', messages: [message(1, now - 60)])
      expect(read.messages.last.external_id).to eq('closed:1')
      tickets.first.merge!(status: 'OPEN', messages: [message(1, now - 60), message(2, now - 30, isReopeningMessage: true)])
      expect(read).to have_attributes(closed: false, messages: have_attributes(size: 2))

      close('1')
      expect(read.messages.last.external_id).to eq('closed:2')
    end

    it 'asks for the request before its messages, so that a closing in between waits for the next listing' do
      tickets << ticket('1', messages: [message(1, now - 60)])

      expect(read).to have_attributes(closed: false, buyer: have_attributes(key: 'counterpart', name: nil))
      expect(calls).to eq(%i[request messages])
    end

    it 'raises what monomarket answers, and nothing else' do
      { problem(404) => errors::NotFound, problem(503) => errors::Unavailable, { status: 200, body: '{}' } => errors::InvalidResponse,
        problem(429) => errors::Throttled }.each do |answer, error|
        tickets.replace([ticket('1', messages: [message(1, now)])])
        next_answers[:request] << answer
        expect { read }.to raise_error(error)
      end
      next_answers[:messages] << { status: 200, body: '[]' }
      expect { read }.to raise_error(errors::InvalidResponse)
    end
  end

  describe '#open_file' do
    let(:own) { "#{MonomarketRequests::ADDRESS}/files/act.pdf" }

    before { allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34']) }

    # The file, and the key each address asked for on the way was given.
    def open_file(ref)
      file = Inclamo::Marketplaces::Values::RemoteFile.new(name: 'act.pdf', content_type: nil, size: nil, ref: ref)
      adapter.open_file(file, &:read)
    end

    def stub_file(url, **answer)
      stub_request(:get, url).to_return do |request|
        given << [url, request.headers['Authorization']]
        { status: 200, body: 'an act', headers: { 'Content-Type' => 'application/pdf' } }.merge(answer)
      end
    end

    def given
      @given ||= []
    end

    it "takes the key to a file on the API's own host" do
      stub_file(own)

      expect(open_file(own)).to eq('an act')
      expect(given).to eq([[own, "Bearer #{key}"]])
    end

    it 'takes it to no other host, port or scheme, however like the own one it looks' do
      ['https://files.example/act.pdf', 'https://seller-api.monomarket.example.test/act.pdf', 'https://seller-api.monomarket.example:8443/act.pdf',
       'http://seller-api.monomarket.example/act.pdf', 'https://files.seller-api.monomarket.example/act.pdf'].each do |url|
        given.clear
        stub_file(url)

        expect(open_file(url)).to eq('an act')
        expect(given).to eq([[url, nil]])
      end
    end

    it 'leaves the key behind where its own host sends it on to another' do
      stub_file(own, status: 302, headers: { 'Location' => 'https://files.example/act.pdf' })
      stub_file('https://files.example/act.pdf')

      expect(open_file(own)).to eq('an act')
      expect(given).to eq([[own, "Bearer #{key}"], ['https://files.example/act.pdf', nil]])
    end

    it 'finds no file without an address, and follows none that is no address' do
      expect { open_file(nil) }.to raise_error(errors::NotFound)
      expect { open_file('act of today.pdf') }.to raise_error(errors::Refused)
    end
  end
end
