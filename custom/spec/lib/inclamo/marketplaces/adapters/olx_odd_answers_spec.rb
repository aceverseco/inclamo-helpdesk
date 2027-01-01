# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/olx_chats')

# OLX where it does not do what its pages lead one to expect: lists cut short
# or changing while they are read, answers in odd forms, a reading that breaks
# off, the hour the clocks go back (capability olx-chat). Whatever it is, no
# message may be lost without a word, and one odd thing costs only itself.
# Every number, name, text and token is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Olx do
  include OlxChats

  let(:now) { Time.utc(2026, 12, 28, 10, 0, 0) }
  # Connected long ago, unlike in the specs of an ordinary reading.
  let(:started_at) { now - 90.days }
  let(:connection) do
    build(:inclamo_marketplace_connection, :signed_in, credentials: { 'access_token' => 'olx-access-for-specs', 'refresh_token' => 'r' },
                                                       started_at: started_at)
  end
  let(:feed) { described_class.feeds(connection).first }
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:row) do
    Struct.new(:site, :kind, :external_id, :seen_marker, :read_marker, :conversation_id, :erased_at, :failures, keyword_init: true)
  end

  around { |example| with_modified_env(INCLAMO_E2E: nil, OLX_UA_CLIENT_ID: '200001', OLX_UA_CLIENT_SECRET: 'olx-secret-for-specs') { example.run } }

  before do
    travel_to(now)
    stub_olx_chats
  end

  def adapter(purpose = :poll)
    Inclamo::Marketplaces.adapter(connection, purpose: purpose)
  end

  def list(cursor)
    adapter.list(feed, cursor: cursor)
  end

  # Every page of the first reading, or no more than `most`.
  def first_reading(cursor = nil, most: 60)
    found = [list(cursor)]
    found << list(found.last.cursor) until found.last.complete || found.size == most
    found
  end

  def shown(pages)
    Array(pages).flat_map { |page| page.threads.map(&:external_id) }
  end

  def quiet_chats(count)
    Array.new(count) { |n| olx_chat("chat-#{n}", olx_message("m-#{n}", now - 1.day - n.minutes, read: true)) }
  end

  def many_messages(count, from:, **)
    Array.new(count) { |n| olx_message(n.to_s, from + n, **) }
  end

  def known(name = 'chat-a', seen: '2:0', read: '1:0', failures: 0)
    row.new(external_id: name, seen_marker: seen, read_marker: read, conversation_id: 77, failures: failures)
  end

  def unknown_yet(name = 'chat-a', seen: '1:1', read: nil, failures: 0, erased_at: nil)
    row.new(external_id: name, seen_marker: seen, read_marker: read, failures: failures, erased_at: erased_at)
  end

  def read(one, since: now - 1.hour, purpose: :poll)
    adapter(purpose).read(one, since: since)
  end

  def failure
    yield
    nil
  rescue StandardError => e
    e
  end

  describe 'messages of which OLX does not show all' do
    # The first fifty of fifty-one, however it is asked: the new one is not there.
    it 'say by how many the chat has grown, whichever way OLX does not page them' do
      olx_chat('chat-a', *many_messages(50, from: now - 20.minutes), olx_message('new', now - 5))

      %i[ignored refused].each do |paging|
        olx_ways[:message_paging] = paging
        reading = read(known(seen: '51:1', read: '50:0'))

        expect(reading.messages.map(&:external_id)).not_to include('new')
        expect(reading.short).to eq(1), paging.to_s
        expect(read(known(seen: '51:1', read: '47:0')).short).to eq(4), paging.to_s
      end
      olx_ways[:message_paging] = :taken
      expect(read(known(seen: '51:1', read: '50:0'))).to have_attributes(short: false, messages: include(have_attributes(external_id: 'new')))
    end

    # Its numbers may be a moment ahead of its messages, or it does not keep all
    # it counts. Asked for the rest it has nothing in either case.
    it 'are not all there is because a further page is empty, unless that is so for many tries' do
      olx_chat('chat-a', olx_message('1', now - 40.days, read: true), olx_message('2', now - 5), total: 60)

      [0, 5].each do |failures|
        one = known(seen: '60:1', read: '58:0', failures: failures)
        expect(read(one)).to have_attributes(short: 2, messages: [have_attributes(external_id: '2')])
        expect(failure { read(one, since: now) }).to be_an_instance_of(errors::InvalidResponse)
      end
      given_up = known(seen: '60:1', read: '58:0', failures: 6)
      expect(read(given_up)).to have_attributes(short: false, messages: [have_attributes(external_id: '2')])
      expect(read(given_up, since: now)).to have_attributes(short: false, messages: [])
    end

    it 'are missing however often it is tried, where OLX does not say that there are no others' do
      olx_chat('chat-a', *many_messages(50, from: now - 20.minutes), olx_message('new', now - 5))

      %i[ignored refused].each do |paging|
        olx_ways[:message_paging] = paging
        expect(read(known(seen: '51:1', read: '49:0', failures: 90)).short).to eq(2), paging.to_s
      end
    end

    it 'say for a chat that was never read how many are new and how many unread ones are missing' do
      olx_chat('chat-a', olx_message('old', now - 100.days, read: true), *many_messages(3, from: now - 60), total: 9, unread: 5)

      %i[taken ignored refused].each do |paging|
        olx_ways[:message_paging] = paging
        expect(read(unknown_yet(seen: '9:5'))).to have_attributes(short: 5, messages: have_attributes(size: 3)), paging.to_s
      end
    end

    it 'are no matter while the number has not grown' do
      olx_ways[:message_paging] = :ignored
      olx_chat('chat-a', olx_message('1', now - 60), total: 3)

      expect(read(known(seen: '3:0', read: '3:1')).short).to be(false)
    end

    it 'leave an old chat of no conversation quiet, unless an unread message is not among them' do
      connection.started_at = now - 2.minutes
      chat = olx_chat('chat-a', olx_message('1', now - 40.days, read: true), olx_message('2', now - 39.days), total: 9)

      %i[taken ignored].each do |paging|
        olx_ways[:message_paging] = paging
        chat[:unread] = 1
        expect(read(unknown_yet, since: now - 30.days).messages).to eq([])
        chat[:unread] = 2
        expect(failure { read(unknown_yet, since: now - 30.days) }).to be_an_instance_of(errors::InvalidResponse)
      end
    end

    # As the count is a moment ahead: OLX takes the offset, and has no more yet.
    it 'make an unread chat a new one in the first reading also where a further page is empty' do
      olx_chat('late', olx_message('1', now - 4.days, read: true), total: 2, unread: 1)
      olx_chat('old', olx_message('1', now - 4.days), total: 7)

      times = first_reading.flat_map(&:threads).to_h { |one| [one.external_id, one.last_message_at] }

      expect(times).to eq('late' => now, 'old' => now - 4.days)
    end

    it 'make an unread chat a new one in the first reading, unless all that is unread is shown' do
      olx_ways[:message_paging] = :ignored
      olx_chat('cut', *many_messages(50, from: now - 3.days, read: true), olx_message('new', now - 5))
      olx_chat('old', olx_message('1', now - 4.days), total: 7)
      olx_chat('empty', total: 1, unread: 1)
      olx_chat('none', total: 0, unread: 1)
      # The unread one that is shown is the seller's own.
      olx_chat('own', olx_message('1', now - 4.days, read: true), olx_message('2', now - 3.days, type: 'sent'), total: 7, unread: 1)

      times = first_reading.flat_map(&:threads).to_h { |one| [one.external_id, one.last_message_at] }

      expect(times).to eq('cut' => now, 'old' => now - 4.days, 'empty' => now, 'none' => now, 'own' => now)
    end
  end

  # What the engine knows of the chat may be some minutes old, and a page may end
  # just there: a reply is looked for, or an answer of the shop's, in all of it.
  describe 'a chat read for a reply' do
    before do
      olx_ways[:page] = 10
      olx_chat('chat-a', *many_messages(10, from: now - 10.minutes), olx_message('ours', now - 5, type: 'sent'))
    end

    def reading
      read(known(seen: '10:0', read: '10:0'), purpose: :reply)
    end

    it 'has its number of messages asked for first' do
      expect(reading).to have_attributes(short: false, messages: end_with(have_attributes(external_id: 'ours')))
      expect(olx_asked).to eq(['/threads/chat-a', '/threads/chat-a/messages', '/threads/chat-a/messages?offset=10'])
    end

    it 'says when a message that may be the reply is not shown' do
      olx_ways[:message_paging] = :refused
      expect(reading.short).to eq(1)

      olx_chats.first[:messages].pop
      expect(reading.short).to be(false)
    end
  end

  # In one second, and the latest first: only the old numbers tell.
  it 'puts messages of one second in the order they were written, where OLX numbers them' do
    olx_ways[:messages] = :newest
    olx_chat('chat-a', *Array.new(3) { |n| olx_message(n.to_s, now - 5, id: 70 + n) })

    expect(read(known(seen: '3:0')).messages.map(&:external_id)).to eq(%w[0 1 2])
  end

  describe 'a page further on that OLX does not give' do
    before { quiet_chats(120) }

    it 'ends the list where OLX goes no further' do
      [400, 404].each do |status|
        olx_answers.clear
        allow(self).to receive(:olx_answer).and_wrap_original do |original, path, query|
          query['offset'].to_i >= 100 ? { status: status, body: { error: { status: status } }.to_json } : original.call(path, query)
        end

        expect(first_reading.map(&:cursor)).to eq(['first 50', 'first 100', 'next 0'])
        expect(list('next 100')).to have_attributes(cursor: 'next 0', threads: have_attributes(size: 50))
      end
      olx_answers_for('/threads', status: 400)
      expect(failure { list('next 100') }).to be_an_instance_of(errors::Refused)
    end

    # Which pages fail, by where they begin: a number, or all in a range.
    def not_given(offsets, status: 500)
      allow(self).to receive(:olx_answer).and_wrap_original do |original, path, query|
        fails = offsets.is_a?(Range) ? offsets.cover?(query['offset'].to_i) : offsets == query['offset'].to_i
        fails ? { status: status, body: '<html></html>' } : original.call(path, query)
      end
    end

    # The cursors of so many readings.
    def cursors(count, cursor)
      Array.new(count) { cursor = list(cursor).cursor }
    end

    it 'keeps back neither what the first page has nor what is behind it, and is asked for again in the next round' do
      olx_chats[3][:messages] << olx_message('new', now)
      [500, 200].each do |status|
        not_given(100, status: status)

        page = list('next 100')

        expect(page).to have_attributes(cursor: 'next 150 1 0', complete: true, problem: nil)
        expect(page.threads.find { |one| one.external_id == 'chat-3' }.marker).to eq('2:1')
        expect(cursors(3, page.cursor)).to eq(['next 0 0 1', 'next 100 0 1', 'next 150 1 1'])
      end
    end

    it 'goes on by as many chats as OLX gives at once' do
      olx_ways[:page] = 20
      not_given(40)

      expect(cursors(2, 'next 40')).to eq(['next 60 1 0', 'next 80 1 0'])
    end

    it 'is a trouble after three rounds, until a round has them all' do
      not_given(100)
      cursor = 'next 0'
      problems = Array.new(9) { list(cursor).tap { |page| cursor = page.cursor }.problem }
      expect(problems).to eq([*[nil] * 7, 'other', 'other'])

      allow(self).to receive(:olx_answer).and_call_original
      problems = Array.new(4) { list(cursor).tap { |page| cursor = page.cursor }.problem }
      expect(problems).to eq(['other', 'other', nil, nil])
      expect(cursor).to eq('next 100')
    end

    # It may answer so to all that is behind the end of its list.
    it 'does not lead ever further on where no page comes' do
      not_given(50..)

      expect(cursors(4, 'next 0')).to eq(['next 100 1 0', 'next 150 2 0', 'next 0 0 1', 'next 100 1 1'])
    end

    it 'is passed over in the first reading too, which ends where several do not come' do
      not_given(50)
      expect(first_reading.map(&:cursor)).to eq(['first 50', 'first 100 1 0', 'first 120 1 0', 'next 0 0 1'])

      not_given(50..)
      expect(first_reading.map { |page| [page.cursor, page.complete] })
        .to eq([['first 50', false], ['first 100 1 0', false], ['first 150 2 0', false], ['next 0 0 1', true]])

      not_given(0)
      expect(failure { list(nil) }).to be_an_instance_of(errors::Unavailable)
    end

    it 'is told to the operator, for nothing else shows it' do
      lines = []
      status = 400
      allow(Rails.logger).to receive(:warn) { |line| lines << line }
      allow(self).to receive(:olx_answer).and_wrap_original do |original, path, query|
        query['offset'].to_i >= 100 ? { status: status, body: '{}' } : original.call(path, query)
      end
      first_reading
      status = 502
      list('next 100')

      expect(lines).to match([a_string_ending_with('goes no further in its list of chats than 100'),
                              a_string_ending_with('did not give its chats from 100 on: Inclamo::Marketplaces::Error::Unavailable')])
      expect(lines.join).not_to match(/olx-access|chat-/)
    end

    it 'is another matter when OLX refuses everything' do
      { 429 => errors::Throttled, 403 => errors::EgressBlocked, 401 => errors::Unauthorized }.each do |status, error|
        OlxChats.forget_calls
        allow(self).to receive(:olx_answer).and_wrap_original do |original, path, query|
          query['offset'] == '100' ? { status: status, body: '' } : original.call(path, query)
        end

        expect(failure { list('next 100') }).to be_an_instance_of(error)
      end
    end
  end

  describe 'the first reading, broken off' do
    before { 12.times { |n| olx_chat("unread-#{n}", olx_message("u-#{n}", now - 1.day - n.minutes)) } }

    it 'keeps the chats it has looked into, and goes on with the next' do
      [[429, '{}'], [403, OlxChats::BLOCK_PAGE], [401, '{"error":"invalid_token"}']].each do |status, body|
        olx_answers_for('/threads/unread-7/messages', status: status, body: body)
        page = list(nil)
        expect(page).to have_attributes(cursor: 'first 7', complete: false, threads: have_attributes(size: 7))
        expect(failure { list(page.cursor) }).to be_a(errors)

        olx_answers.clear
        OlxChats.forget_calls
        expect(shown(first_reading(page.cursor))).to eq((7..11).map { |n| "unread-#{n}" })
      end
    end

    it 'does not wait for a chat OLX never answers about, nor long for any' do
      stub_request(:get, "#{OlxChats::PARTNER}/threads/unread-0/messages").to_timeout
      allow(Process).to receive(:clock_gettime).and_call_original
      clock = 0
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { clock += 4 }

      page = list(nil)

      expect(page.threads.first).to have_attributes(external_id: 'unread-0', last_message_at: now)
      expect(page.threads.size).to be_between(1, 6)
      expect(page).to have_attributes(complete: false, cursor: "first #{page.threads.size}")
    end

    # Three chats are written in between the pages, and two are deleted.
    it 'shows every chat there is, whatever moves between its pages' do
      quiet_chats(140)
      names = olx_chats.pluck(:uuid)
      pages = [list(nil)]
      { 0 => 90, 1 => 120, 2 => 30 }.each_value do |place|
        chat = olx_chats.find { |one| one[:uuid] == "chat-#{place}" }
        chat[:messages] << olx_message("late-#{place}", now)
        pages << list(pages.last.cursor)
      end
      gone = olx_chats.select { |chat| %w[unread-3 chat-1].include?(chat[:uuid]) }.each { |chat| olx_chats.delete(chat) }.pluck(:uuid)
      pages.concat(first_reading(pages.last.cursor))
      later = Array.new(6).inject([list(pages.last.cursor)]) { |found, _| [*found, list(found.last.cursor)] }

      expect(shown([*pages, *later]).uniq).to include(*names - gone)
      markers = [*pages, *later].flat_map(&:threads).to_h { |one| [one.external_id, one.marker] }
      expect(markers.values_at('chat-90', 'chat-120', 'chat-30')).to eq(%w[2:1 2:1 2:1])
    end

    it 'shows the same for the same cursor' do
      [nil, 'next 0'].each do |cursor|
        before = list(cursor)
        expect(list(cursor)).to eq(before)
      end
    end
  end

  it 'reads a thousand chats and a thousand messages, each once' do
    olx_ways[:messages] = :newest
    quiet_chats(1000)
    olx_chat('chat-a', *many_messages(1000, from: now - 50.minutes))

    pages = first_reading
    messages = read(known(seen: '1000:1000', read: '0:0')).messages

    expect(shown(pages)).to match_array(olx_chats.pluck(:uuid))
    expect(messages.map(&:external_id)).to eq((0...1000).map(&:to_s))
  end

  describe 'an answer in another form' do
    it 'costs a chat nothing where only the unread number is missing, or a number is a text' do
      quiet_chats(1)
      [[{ unread_count: nil }, '1:0'], [{ total_count: '4', unread_count: '1' }, '4:1']].each do |fields, marker|
        olx_answers_for('/threads', status: 200, body: { data: [olx_chat_row(olx_chats.first).merge(fields)] })

        expect(list('next 0').threads.sole.marker).to eq(marker)
      end
    end

    it 'is no trouble of ours: only errors an adapter may raise come out' do
      odd = [nil, 0, -1, '', '12 3', '../users/me', 5.5, true, [], {}, 'x' * 300]
      row = olx_chat_row(olx_chat('chat-a', olx_message('1', now - 5)))
      odd.product(%i[advert_id interlocutor_id created_at total_count unread_count uuid]).each do |value, field|
        olx_answers.clear
        given = row.merge(field => value)
        olx_answers_for('/threads', status: 200, body: [given])
        olx_answers_for('/threads/chat-a', status: 200, body: given)

        [-> { list(nil) }, -> { list('next 0') }, -> { read(unknown_yet) }].each do |call|
          expect(failure(&call)).to be_nil.or(be_a(errors)), "#{field} #{value.inspect}"
        end
      end
      expect(olx_asked.grep(%r{/(users|adverts)/}).uniq).to contain_exactly('/users/5100', '/adverts/6100')
    end

    # A person who left OLX has no number of his own.
    it 'does not make one buyer of all whose number is none' do
      [0, nil, ''].each { |number| olx_chat("chat-#{number.inspect.hash.abs}", olx_message('1', now), buyer: number) }

      expect(list('next 0').threads.map { |one| one.buyer.key }).to match_array(olx_chats.pluck(:uuid))
    end

    it 'costs only the message that is none' do
      message = olx_message_row(olx_message('2', now - 5))
      olx_answers_for('/threads/chat-a/messages', status: 200, body: [nil, message, 'text', []])

      expect(read(known(seen: '1:1', read: '0:0')).messages.map(&:external_id)).to eq(['2'])
    end

    # Thirteen rows of one message, more than a page of them.
    it 'goes on by what came, also where little of it is new' do
      olx_ways[:page] = 10
      messages = many_messages(30, from: now - 5.minutes)
      messages[3..15].each { |message| message[:uuid] = '2' }
      olx_chat('chat-a', *messages)

      expect(read(known(seen: '30:1', read: '0:0')).messages.map(&:external_id)).to eq([*0..2, *16..29].map(&:to_s))
    end
  end

  describe "the seller's own purchase" do
    before { olx_chat('chat-p', olx_message('1', now - 60, type: 'sent'), olx_message('2', now), advert: 6900) }

    it 'is not decided by an answer about the advert that holds none' do
      [{ error: { status: 404 } }, { data: { error: { status: 404 } } }, { data: [] }, { data: { id: 7, title: 'Another' } }].each do |body|
        olx_answers_for('/adverts/6900', status: 200, body: body)

        expect(failure { read(unknown_yet('chat-p')) }).to be_an_instance_of(errors::InvalidResponse), body.inspect
      end
    end

    it 'is one also where OLX no longer names the advert' do
      olx_chats.first[:advert_id] = nil

      expect(read(unknown_yet('chat-p')).to_h).to include(messages: [], buyer: nil)
    end

    # The answer to it is counted a moment before it is shown.
    it 'is not taken for a chat of a buyer while OLX counts more than it shows' do
      olx_answers_for('/adverts/6900', status: 404)
      olx_chats.first[:messages].pop
      olx_chats.first.update(total: 2, unread: 1)

      %i[taken ignored refused].each do |paging|
        olx_ways[:message_paging] = paging
        expect(failure { read(unknown_yet('chat-p')) }).to be_an_instance_of(errors::InvalidResponse), paging.to_s
      end
    end
  end

  # There is nothing that is new, and nobody to ask about.
  describe 'a chat whose buyer was erased here' do
    let(:erased) { unknown_yet(seen: '2:1', read: '1:1', erased_at: now - 60) }

    it 'has nothing more when all that is new was written before' do
      olx_chat('chat-a', olx_message('1', now - 2.hours), olx_message('2', now - 90))

      expect(read(erased, since: now - 60).to_h).to eq(messages: [], closed: false, buyer: nil, short: false)
      expect(olx_calls).not_to include('/users/:id')
    end

    it 'may have a message that is not shown yet, or a new one' do
      chat = olx_chat('chat-a', olx_message('1', now - 2.hours), total: 2)
      expect(failure { read(erased, since: now - 60) }).to be_an_instance_of(errors::InvalidResponse)

      chat[:messages] << olx_message('2', now - 5)
      expect(read(erased, since: now - 60)).to have_attributes(messages: [have_attributes(external_id: '2')], buyer: have_attributes(key: '5100'))
    end
  end

  # Taken for one of the past, a new message would be lost without a word.
  describe 'a message whose time cannot be read' do
    def times(*names)
      read(known(seen: '3:1', read: '0:0'), since: now - 30.days).messages.to_h { |one| [one.external_id, one.written_at] }.values_at(*names)
    end

    it 'has the time of the one after it, and the last is of now, whichever end the list begins at' do
      olx_chat('chat-a', olx_message('1', now - 5.days, read: true), olx_message('2', now - 4.days, created_at: nil),
               olx_message('3', now - 3.days, read: true), olx_message('4', now - 5, created_at: nil))

      %i[oldest newest].each do |order|
        olx_ways[:messages] = order
        expect(times('1', '2', '3', '4')).to eq([now - 5.days, now - 3.days, now - 3.days, now]), order.to_s
      end
    end

    it 'is of now where nothing tells which end that is, and makes its chat a new one in the first reading' do
      olx_chat('chat-a', olx_message('1', now - 5.days, read: true), olx_message('2', now - 10, created_at: nil))

      %i[oldest newest].each do |order|
        olx_ways[:messages] = order
        expect(times('1', '2')).to eq([now - 5.days, now]), order.to_s
        expect(list(nil).threads.sole.last_message_at).to eq(now), order.to_s
      end
    end
  end

  # On the last Sunday of October the hour from three to four comes twice.
  describe 'the hour the clocks go back' do
    let(:summer) { Time.utc(2026, 10, 25, 0, 50) } # 03:50 by the clock
    let(:winter) { Time.utc(2026, 10, 25, 1, 10) } # 03:10, twenty minutes later

    def times(at:)
      travel_to(at)
      read(known(seen: '3:1', read: '0:0'), since: winter - 1.day).messages.to_h { |one| [one.external_id, one.written_at] }
    end

    it 'keeps the order, and gives a message the time it was written' do
      olx_chat('chat-a', olx_message('before', summer - 1.hour), olx_message('summer', summer), olx_message('winter', winter))

      %i[oldest newest].each do |order|
        olx_ways[:messages] = order
        [winter + 5, winter + 3.hours].each do |at|
          expect(times(at: at)).to eq('before' => summer - 1.hour, 'summer' => summer, 'winter' => winter), "#{order} #{at}"
        end
      end
    end

    # Nothing but these two is in the chat, so their times say the wrong thing.
    it 'goes by the old numbers of OLX, or else takes the first for the oldest' do
      [[4, 5, %i[oldest newest]], [:none, :none, %i[oldest]]].each do |first, second, orders|
        olx_chats.clear
        olx_chat('chat-a', olx_message('summer', summer, id: first), olx_message('winter', winter, id: second))
        orders.each do |order|
          olx_ways[:messages] = order
          expect(times(at: winter + 5).to_a).to eq([['summer', summer], ['winter', winter]]), "#{first} #{order}"
        end
      end
    end

    it 'takes no message for one of an hour ago, nor for one to come' do
      olx_chat('chat-a', olx_message('winter', winter))
      # OLX's clock may be some seconds ahead of ours.
      [winter + 5, winter - 5].each { |at| expect(times(at: at)).to eq('winter' => winter) }

      olx_chats.clear
      olx_chat('chat-a', olx_message('summer', summer))
      expect(times(at: summer + 5)).to eq('summer' => summer)
      olx_chats.first[:messages].first[:more] = { created_at: '2026-10-25T03:50:00+03:00' }
      expect(times(at: winter + 1.day)).to eq('summer' => summer)
    end
  end

  describe 'sending' do
    it 'does not take a page for a message that was taken' do
      call = "#{OlxChats::PARTNER}/threads/chat-a/messages"
      unit = Inclamo::Marketplaces::Values::Unit.new(kind: :text, text: 'It is still for sale', files: [])
      [['<!DOCTYPE html><html></html>', {}], ['Please wait', { 'Content-Type' => 'text/html; charset=utf-8' }]].each do |body, headers|
        stub_request(:post, call).to_return(status: 200, body: body, headers: headers)

        expect(failure { adapter(:reply).deliver(known, unit) })
          .to be_an_instance_of(errors::InvalidResponse).and(have_attributes(outcome_unknown?: true)), body
      end
    end
  end

  # A 401 or a 403 of a file does not tell whose it is.
  describe 'a file OLX does not give' do
    let(:url) { "#{OlxChats::PARTNER}/threads/chat-a/messages/7/attachments/0" }
    let(:file) { Inclamo::Marketplaces::Values::RemoteFile.new(name: 'lamp.png', content_type: nil, size: nil, ref: url) }

    before { allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34']) }

    it 'may come when the block is over, or with another access' do
      [[403, OlxChats::BLOCK_PAGE, errors::EgressBlocked],
       [401, '{"error":"invalid_token"}', errors::Unauthorized]].each do |status, body, error|
        olx_answers_for(URI(url).path.delete_prefix('/api/partner'), status: status, body: body)
        olx_answers_for('/users/me', status: status, body: body)

        expect(failure { adapter.open_file(file, &:read) }).to be_an_instance_of(error)
      end
    end
  end
end
