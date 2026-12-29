# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/olx_chats')

# How the chats of an OLX account are found and read (capability olx-chat).
# Every number, name, text and token is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Olx do
  include OlxChats

  let(:now) { Time.utc(2026, 12, 28, 10, 0, 0) }
  let(:started_at) { now - 2.minutes }
  let(:connection) do
    build(:inclamo_marketplace_connection, :signed_in, credentials: { 'access_token' => 'olx-access-for-specs', 'refresh_token' => 'r' },
                                                       started_at: started_at)
  end
  let(:feed) { described_class.feeds(connection).first }
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:values) { Inclamo::Marketplaces::Values }
  # What the engine's row of a dialog tells.
  let(:row) do
    Struct.new(:site, :kind, :external_id, :seen_marker, :read_marker, :conversation_id, :erased_at, :failures, keyword_init: true)
  end

  around { |example| with_modified_env(INCLAMO_E2E: nil, OLX_UA_CLIENT_ID: '200001', OLX_UA_CLIENT_SECRET: 'olx-secret-for-specs') { example.run } }

  before do
    travel_to(now)
    stub_olx_chats
  end

  def adapter
    Inclamo::Marketplaces.adapter(connection, purpose: :poll)
  end

  def list(cursor)
    adapter.list(feed, cursor: cursor)
  end

  # The pages of the first reading.
  def first_reading
    found = [list(nil)]
    found << list(found.last.cursor) until found.last.complete || found.size > 20
    found
  end

  # The cursor the first reading ends with, with nothing noted of its calls.
  def after_first_reading
    first_reading.last.cursor.tap { olx_asked.clear }
  end

  # So many readings later on, one a minute: what each showed, and the calls.
  def readings(count, cursor)
    Array.new(count) do
      travel(1.minute)
      page = list(cursor)
      cursor = page.cursor
      page
    end
  end

  def quiet_chats(count, from: 0, **)
    Array.new(count) { |n| olx_chat("chat-#{from + n}", olx_message("m-#{from + n}", now - 1.day - (from + n).minutes, read: true), **) }
  end

  def shown(pages)
    Array(pages).flat_map { |page| page.threads.map(&:external_id) }
  end

  def thread(name, seen: nil, read: nil, conversation: nil, failures: 0)
    row.new(external_id: name, seen_marker: seen, read_marker: read, conversation_id: conversation, failures: failures)
  end

  # A chat that has a conversation here.
  def known(name = 'chat-a', seen: '2:0', read: '1:0')
    thread(name, seen: seen, read: read, conversation: 77)
  end

  def read(one, since: now - 1.day)
    adapter.read(one, since: since)
  end

  describe 'the first reading' do
    it 'shows every chat with its numbers, page by page until an empty one, and looks into the unread ones only' do
      quiet_chats(120)
      olx_chat('chat-new', olx_message('n-1', now - 1.hour, read: true), olx_message('n-2', now - 30), buyer: 5101)

      pages = first_reading

      expect(pages.map { |page| [page.threads.size, page.cursor, page.complete] })
        .to eq([[50, 'first 50', false], [50, 'first 100', false], [21, 'first 121', false], [0, 'next 0', true]])
      expect(shown(pages).uniq.size).to eq(121)
      expect(pages.first.threads.first.to_h).to include(site: nil, kind: 'chat', external_id: 'chat-new', marker: '2:1', last_message_at: now - 30,
                                                        subject: nil, account_id: nil, messages: nil)
      expect(pages.first.threads.first.buyer).to have_attributes(key: '5101', name: nil, phone: nil)
      expect(pages.flat_map(&:threads).drop(1).map(&:last_message_at)).to all(be_nil)
      expect(olx_asked).to eq(['/threads?limit=50&offset=0', '/threads/chat-new/messages', '/threads?limit=50&offset=50',
                               '/threads?limit=50&offset=100', '/threads?limit=50&offset=121'])
    end

    it 'looks into twenty unread chats at most in one go, and goes on with the next one' do
      45.times { |n| olx_chat("unread-#{n}", olx_message("u-#{n}", now - 1.day - n.minutes)) }
      quiet_chats(5, from: 2000)

      pages = first_reading

      expect(pages.map { |page| page.threads.count(&:last_message_at) }).to eq([20, 20, 5, 0])
      expect(shown(pages)).to match_array(olx_chats.pluck(:uuid))
      expect(pages.flat_map(&:threads).index_by(&:external_id)['unread-44'].last_message_at).to eq(now - 1.day - 44.minutes)
      expect(olx_calls).to eq('/threads' => 4, '/threads/:id/messages' => 45)
    end

    it 'needs one call for an account without chats' do
      expect(first_reading.map(&:to_h)).to eq([{ threads: [], cursor: 'next 0', complete: true, problem: nil }])
      expect(list('next 0').cursor).to eq('next 0')
      expect(olx_asked.size).to eq(2)
    end

    it 'takes an unread chat it cannot look into for a new one, and is not held up by it' do
      olx_chat('chat-a', olx_message('a-1', now - 2.days))
      olx_chat('chat-b', olx_message('b-1', now - 3.days))
      [500, 404, 400].each do |status|
        olx_answers_for('/threads/chat-a/messages', status: status)

        expect(list(nil).threads.map { |one| [one.external_id, one.last_message_at] }).to eq([['chat-a', now], ['chat-b', now - 3.days]])
      end
      olx_answers_for('/threads/chat-a/messages', status: 200, body: [{ uuid: 'a-1', created_at: 'yesterday', type: 'received', text: 'Hello' }])
      expect(list(nil).threads.first.last_message_at).to eq(now)
    end

    it 'stops where OLX gives nothing to anybody, and has lost no chat then' do
      olx_chat('chat-a', olx_message('a-1', now - 30))
      { [429, {}] => errors::Throttled, [403, OlxChats::BLOCK_PAGE] => errors::EgressBlocked,
        [401, { error: 'invalid_token' }] => errors::Unauthorized }.each do |(status, body), error|
        olx_answers_for('/threads/chat-a/messages', status: status, body: body)

        expect { list(nil) }.to raise_error(an_instance_of(error))
      end
    end
  end

  describe 'a later reading' do
    it 'asks for the list once a minute while it has one page, and for a second page every five minutes' do
      quiet_chats(30)
      cursor = after_first_reading

      pages = readings(12, cursor)

      expect(pages.map(&:complete)).to all(be(true))
      expect(olx_asked.tally).to eq('/threads?limit=50&offset=0' => 12, '/threads?limit=50&offset=30' => 3)
      expect(pages.first.cursor).to eq('rest 2026-12-28T10:06:00Z')
    end

    it 'asks for two pages of a longer list: the first, and the others in turn' do
      quiet_chats(120)

      pages = readings(4, after_first_reading)

      expect(olx_asked.each_slice(2).map(&:last)).to eq(%w[50 100 120 50].map { |offset| "/threads?limit=50&offset=#{offset}" })
      expect(olx_asked.each_slice(2).map(&:first).uniq).to eq(['/threads?limit=50&offset=0'])
      expect(shown(pages.first(2)).uniq.size).to eq(120)
      expect(olx_calls.keys).to eq(['/threads'])
    end

    # Whatever the order: one of 120 chats, far down the list, gets a message.
    { latest: [5, 1], newest: [5, 2], oldest: [110, 2] }.each do |order, (place, within)|
      it "finds the chat a buyer wrote in when OLX lists the #{order} first, by reading #{within}" do
        olx_ways[:chats] = order
        quiet_chats(120)
        cursor = after_first_reading
        olx_chats[place][:messages] << olx_message('late', now + 10)

        found = readings(within, cursor).map { |page| page.threads.find { |one| one.external_id == "chat-#{place}" }&.marker }

        expect(found.last).to eq('2:1')
        expect(found[0...-1]).not_to include('2:1')
      end
    end

    it 'goes on by what came where OLX gives fewer than it was asked for' do
      olx_ways.merge!(page: 20, chats: :oldest)
      quiet_chats(70)

      expect(first_reading.map(&:cursor)).to eq(['first 20', 'first 40', 'first 60', 'first 70', 'next 0'])
      olx_asked.clear
      pages = readings(3, 'next 0')
      expect(shown(pages).uniq.size).to eq(70)
      expect(olx_asked.each_slice(2).map(&:last)).to eq(%w[20 40 60].map { |offset| "/threads?limit=50&offset=#{offset}" })
    end

    # Between the two calls of a reading somebody writes in chat-55: it goes to
    # the top, and pushes chat-49 to the second page, where it is seen again.
    it 'shows a chat that moves between the pages once, as the later answer has it' do
      quiet_chats(60)
      allow(self).to receive(:olx_list).and_wrap_original do |original|
        if olx_asked.size == 2
          olx_chats[55][:messages] << olx_message('late', now + 1)
          olx_chats[49][:unread] = 1
        end
        original.call
      end

      page = list('next 0')

      expect(shown(page)).to match_array(olx_chats.pluck(:uuid) - ['chat-55'])
      expect(page.threads.find { |one| one.external_id == 'chat-49' }.marker).to eq('1:1')
      expect(list(page.cursor).threads.first).to have_attributes(external_id: 'chat-55', marker: '2:1')
    end

    it 'does not lose a chat that slips to a page it has passed: the next round has it' do
      olx_ways[:chats] = :oldest
      quiet_chats(160)
      cursor = readings(1, after_first_reading).last.cursor
      olx_chats.shift(10) # deleted at OLX, so that chat-105 is on the page that was read already
      olx_chats.find { |chat| chat[:uuid] == 'chat-105' }[:messages] << olx_message('late', now + 70)

      found = readings(6, cursor).map { |page| page.threads.any? { |one| one.external_id == 'chat-105' && one.marker == '2:1' } }

      expect(found.index(true)).to be_between(1, 4)
    end

    it 'tells a time to nobody: OLX has none' do
      olx_chat('chat-a', olx_message('a-1', now))

      expect(list('next 0').threads.map(&:last_message_at)).to eq([nil])
      expect(olx_calls).to eq('/threads' => 2)
    end

    it 'takes a list with the wrapper and without it, and no other answer' do
      olx_chat('chat-a', olx_message('a-1', now))
      [true, false].each do |wrapped|
        olx_ways[:wrapped] = wrapped
        expect(shown(list('next 0'))).to eq(['chat-a'])
      end
      ['{}', '{"data":{}}', '[{"id":1}]', '[{"uuid":"chat-a","total_count":"many","unread_count":0}]', '["chat-a"]'].each do |body|
        olx_answers_for('/threads', status: 200, body: body)
        expect { list('next 0') }.to raise_error(an_instance_of(errors::InvalidResponse)), body
      end
    end

    it 'leaves out a row that is no chat and counts it' do
      quiet_chats(3)
      olx_answers_for('/threads', status: 200, body: { data: [*olx_chats.map { |chat| olx_chat_row(chat) }, {}] })

      expect(shown(list('next 0'))).to eq(%w[chat-0 chat-1 chat-2])
      expect(olx_asked.last).to eq('/threads?limit=50&offset=4')
    end
  end

  describe 'the marker' do
    def marker
      list('next 0').threads.sole.marker
    end

    it 'changes with a message of either side, with one read in the app, and with nothing else' do
      chat = olx_chat('chat-a', olx_message('a-1', now - 60))
      first = marker
      expect(marker).to eq(first)

      chat[:messages] << olx_message('a-2', now, type: 'sent', read: true)
      second = marker
      chat[:messages].each { |message| message[:read] = true }

      expect([first, second, marker]).to eq(%w[1:1 2:1 2:0])
    end

    it 'changes when one message goes and another comes' do
      chat = olx_chat('chat-a', olx_message('a-1', now - 60, read: true), olx_message('a-2', now - 50, read: true))
      first = marker
      chat[:messages].shift
      chat[:messages] << olx_message('a-3', now)

      expect([first, marker]).to eq(%w[2:0 2:1])
    end
  end

  describe 'the messages of a chat' do
    def texts(one = known, **)
      read(one, **).messages.map(&:text)
    end

    it 'come oldest first from either order, those of one second as they were written' do
      olx_chat('chat-a', olx_message('1', now - 90, 'First'), olx_message('2', now - 60, 'Second'), olx_message('3', now - 60, 'Third'),
               olx_message('4', now - 30, 'Fourth'))

      %i[oldest newest].each do |order|
        olx_ways[:messages] = order
        expect(texts(known(seen: '4:0'))).to eq(%w[First Second Third Fourth])
      end
    end

    it 'are asked for once, without a parameter OLX does not name' do
      olx_chat('chat-a', olx_message('1', now - 90), olx_message('2', now - 60, type: 'sent'))

      reading = read(known)

      expect(olx_asked).to eq(['/threads/chat-a/messages'])
      expect(reading).to have_attributes(closed: false, buyer: nil)
      expect(reading.messages.map { |one| [one.external_id, one.author, one.subject] }).to eq([['1', :buyer, nil], ['2', :shop, nil]])
    end

    it 'are all read where a page holds fewer than the chat has, in either order' do
      olx_ways[:page] = 20
      olx_chat('chat-a', *Array.new(50) { |n| olx_message(n.to_s, now - 1.hour + n) })

      %i[oldest newest].each do |order|
        olx_asked.clear
        olx_ways[:messages] = order
        expect(read(known(seen: '50:1', read: '50:0')).messages.map(&:external_id)).to eq((0...50).map(&:to_s))
        expect(olx_asked).to eq(['/threads/chat-a/messages', '/threads/chat-a/messages?offset=20', '/threads/chat-a/messages?offset=40'])
      end
    end

    # The numbers of a chat and its messages need not agree: one was deleted, one
    # came between the two calls, or OLX does not count the seller's own.
    it 'are asked for until nothing new comes where their number is not the one of the list' do
      olx_ways[:page] = 20
      olx_chat('chat-a', *Array.new(25) { |n| olx_message(n.to_s, now - 1.hour + n) })

      { '19:0' => 3, '40:0' => 3, nil => 3, '25:0' => 2 }.each do |seen, calls|
        olx_asked.clear
        expect(read(known(seen: seen, read: seen)).messages.size).to eq(25), seen.inspect
        expect(olx_asked.size).to eq(calls), seen.inspect
      end
    end

    it 'do not go round where OLX does not page them, or refuses to' do
      olx_ways.merge!(page: 20, messages: :newest)
      olx_chat('chat-a', *Array.new(50) { |n| olx_message(n.to_s, now - 49 + n) })

      %i[ignored refused].each do |paging|
        olx_asked.clear
        olx_ways[:message_paging] = paging
        expect(read(known(seen: '50:1', read: '49:0')).messages.map(&:external_id)).to eq((30...50).map(&:to_s))
        expect(olx_asked.size).to eq(2)
      end
    end

    # The oldest twenty of fifty, and no way to the others.
    it 'are not taken for all there is where the new ones cannot be had' do
      olx_ways.merge!(page: 20, message_paging: :ignored)
      olx_chat('chat-a', *Array.new(50) { |n| olx_message(n.to_s, now - 5.minutes + (n * 6)) })

      [known(seen: '50:1', read: '49:0'), thread('chat-a', seen: '50:1')].each do |one|
        expect { read(one, since: now - 30.days) }.to raise_error(an_instance_of(errors::InvalidResponse))
      end
    end

    it 'are those written since a time, that second included' do
      olx_chat('chat-a', olx_message('1', now - 61, 'Before'), olx_message('2', now - 60, 'Then'), olx_message('3', now - 30, 'After'))

      expect(texts(known(seen: '3:0'), since: now - 60 + 0.4)).to eq(%w[Then After])
    end

    it 'have their time in Kyiv, in winter and in summer' do
      olx_answers_for('/threads/chat-a/messages', status: 200, body: { data: [
                        { uuid: '1', created_at: '2026-01-30 08:26:36', type: 'received', text: 'Winter' },
                        { uuid: '2', created_at: '2026-07-30 08:26:36', type: 'received', text: 'Summer' },
                        { uuid: '3', created_at: '2026-12-28T11:59:00+02:00', type: 'received', text: 'With a zone' },
                        { uuid: '4', created_at: '2026-12-28 04:59:30.250 -0500', type: 'received', text: 'With another' }
                      ] })

      expect(read(known(seen: '4:0'), since: 1.year.ago).messages.map(&:written_at))
        .to eq([Time.utc(2026, 1, 30, 6, 26, 36), Time.utc(2026, 7, 30, 5, 26, 36), now - 60, now - 29.75])
    end

    it 'come with the wrapper and without it, and in no other form' do
      olx_chat('chat-a', olx_message('1', now - 60), olx_message('2', now))
      [true, false].each do |wrapped|
        olx_ways[:wrapped] = wrapped
        expect(read(known).messages.size).to eq(2)
      end
      ['{}', '["Hello"]', '{"data":null}', '[{"uuid":"1","created_at":"yesterday","type":"received","text":"Hello"}]'].each do |body|
        olx_answers_for('/threads/chat-a/messages', status: 200, body: body)
        expect { read(known) }.to raise_error(an_instance_of(errors::InvalidResponse)), body
      end
    end

    it 'say nothing of a chat OLX does not have' do
      expect { read(known('gone')) }.to raise_error(an_instance_of(errors::NotFound))
    end
  end

  # Were OLX's clock another one, a new message would look some hours old.
  describe 'a chat that has grown and shows nothing new' do
    before { olx_chat('chat-a', olx_message('1', now - 2.hours, read: true), olx_message('2', now - 119.minutes, read: true)) }

    def outcome(one, since: now - 1.hour)
      read(one, since: since).messages.map(&:external_id)
    rescue errors => e
      e.class
    end

    it 'is not read, so that nothing is lost without a word' do
      expect(outcome(known)).to eq(errors::InvalidResponse)
      # Nor when it has no conversation yet: what is new is newer than the connection.
      expect(outcome(thread('chat-a', seen: '2:0', read: '1:0'), since: now - 30.days)).to eq(errors::InvalidResponse)
    end

    it 'is what a clock in another zone looks like' do
      olx_ways[:zone] = ActiveSupport::TimeZone['UTC']
      olx_chats.first[:messages] << olx_message('3', now - 5)
      expect(outcome(known(seen: '3:1', read: '2:0'))).to eq(errors::InvalidResponse)

      olx_ways[:zone] = OlxChats::KYIV
      expect(outcome(known(seen: '3:1', read: '2:0'))).to eq(['3'])
    end

    it 'is no matter where the number did not grow, or was not known' do
      ['2:0', '2:1', '3:0', nil].each { |before| expect(outcome(known(read: before))).to eq([]), before.inspect }
      expect(outcome(thread('chat-a', seen: '2:0'), since: now - 30.days)).to eq(%w[1 2])
    end
  end

  describe 'one message' do
    # As it is read between two others.
    def entry(**fields)
      olx_chats.clear
      olx_chat('chat-a', olx_message('6', now - 7), olx_message('7', now - 5, **fields), olx_message('8', now - 3))
      messages = read(known(seen: '3:0')).messages
      expect(messages.map(&:text).values_at(0, 2)).to eq(['Text 6', 'Text 8'])
      messages.second
    end

    let(:unknown) { 'inclamo.marketplaces.messages.unknown' }

    it "is the buyer's or the seller's, as OLX says" do
      expect(entry).to have_attributes(external_id: '7', author: :buyer, text: 'Text 7', label: nil, files: [], written_at: now - 5,
                                       unreadable: false)
      expect(entry(type: 'sent')).to have_attributes(author: :shop, label: nil)
      expect(entry(text: "One\n\ntwo\u0000")).to have_attributes(text: "One\n\ntwo")
    end

    it "is a line of ours for a type OLX has added since, and never the buyer's" do
      [{ type: 'notice' }, { type: 'delivery', text: nil }].each do |fields|
        expect(entry(**fields)).to have_attributes(author: :system, label: unknown, unreadable: false), fields.inspect
      end
    end

    it 'may have no text: then it has files, or a line that it cannot be shown' do
      picture = { name: 'lamp.png', url: "#{OlxChats::PARTNER}/threads/chat-a/messages/7/attachments/0" }
      cv = { name: 'cv.pdf', url: 'https://files.example/cv/7' }

      with_files = entry(text: nil, attachments: [picture, 'text'], cvs: [cv, {}])

      expect(with_files).to have_attributes(author: :buyer, text: nil, label: nil)
      expect(with_files.files.map(&:to_h)).to eq([{ name: 'lamp.png', content_type: nil, size: nil, ref: picture[:url] },
                                                  { name: 'cv.pdf', content_type: nil, size: nil, ref: cv[:url] },
                                                  { name: 'file', content_type: nil, size: nil, ref: nil }])
      [nil, ' '].each { |text| expect(entry(text: text)).to have_attributes(author: :buyer, label: unknown) }
    end

    it 'is unreadable where it lacks what it cannot do without, and keeps its place' do
      [{ created_at: :none }, { created_at: 'yesterday' }, { created_at: '2026-13-40 10:00:00' }, { created_at: 5 }, { type: nil }, { uuid: nil },
       { text: { body: 'Hello' } }, { attachments: 'lamp.png' }, { cvs: 5 }].each do |fields|
        message = entry(**fields.key?(:uuid) ? { uuid: :none } : fields)

        expect(message).to have_attributes(unreadable: true, author: :system, text: nil, label: nil, files: []), fields.inspect
        expect(message.written_at).to be_between(now - 7, now - 3), fields.inspect
      end
    end

    it 'has a name of ours where OLX gives none, the same whether it is read there or not' do
      first = entry(uuid: :none).external_id

      expect(first).to start_with('?')
      expect(entry(uuid: :none, is_read: true).external_id).to eq(first)
      expect(entry(uuid: :none, text: 'Another').external_id).not_to eq(first)
    end

    it 'prints nothing of what somebody wrote' do
      reading = read(thread(olx_chat('chat-b', olx_message('1', now, 'My address is'), buyer: 5107)[:uuid]))

      expect(reading.buyer.name).to eq('Buyer 5107')
      row = { 'uuid' => '1', 'created_at' => '2026-12-28 11:00:00', 'type' => 'received', 'text' => 'My address is', 'phone' => '+15005550123' }
      entry = described_class::Entry.new(row, OlxChats::KYIV)
      expect("#{reading.inspect} #{reading.messages.first} #{adapter.inspect} #{entry.inspect} #{entry.message(nil).inspect}")
        .not_to match(/My address|Buyer 5107|olx-access|5005550123/)
    end
  end

  describe 'who writes, and about what' do
    it 'costs three calls more, once: a chat with a conversation is one call' do
      olx_chat('chat-a', olx_message('1', now - 60), buyer: 5101, advert: 6101)

      reading = read(thread('chat-a', seen: '1:1'))

      expect(olx_asked).to eq(['/threads/chat-a', '/threads/chat-a/messages', '/adverts/6101', '/users/5101'])
      expect(reading.buyer.to_h).to eq(key: '5101', name: 'Buyer 5101', phone: nil, attributes: {})
      expect(reading.messages.sole.subject.to_h).to eq(type: 'advert', id: '6101', title: 'Advert 6101', url: 'https://www.olx.ua/d/ID6101.html')

      olx_asked.clear
      expect(read(known(seen: '1:1', read: nil)).buyer).to be_nil
      expect(olx_asked).to eq(['/threads/chat-a/messages'])
    end

    it 'does without a name OLX does not give' do
      olx_chat('chat-a', olx_message('1', now - 60), buyer: 5101)
      [404, 400, 403, 500].each do |status|
        olx_answers_for('/users/5101', status: status)

        expect(read(thread('chat-a')).buyer).to have_attributes(key: '5101', name: nil), status.to_s
      end
      [[], { name: 5 }, { name: ' ' }].each do |body|
        olx_answers_for('/users/5101', status: 200, body: { data: body })
        expect(read(thread('chat-a')).buyer).to have_attributes(key: '5101', name: nil), body.inspect
      end
      olx_answers.clear
      stub_request(:get, "#{OlxChats::PARTNER}/users/5101").to_timeout
      expect(read(thread('chat-a')).buyer).to have_attributes(key: '5101', name: nil)
    end

    it 'has the number of an advert OLX does not show, for a chat the buyer began' do
      olx_chat('chat-a', olx_message('1', now - 60), olx_message('2', now, type: 'sent'), advert: 6101)
      [404, 403, 400, 500].each do |status|
        olx_answers_for('/adverts/6101', status: status)

        reading = read(thread('chat-a'))

        expect(reading.messages.map { |one| one.subject.to_h }.uniq).to eq([{ type: 'advert', id: '6101', title: nil, url: nil }]), status.to_s
        expect(reading.messages.map(&:author)).to eq(%i[buyer shop])
      end
    end

    it 'takes no address for the advert that is not one' do
      olx_chat('chat-a', olx_message('1', now), advert: 6101)
      ['javascript:alert(1)', 'https://www.olx.ua/d/x y', nil, 5].each do |url|
        olx_answers_for('/adverts/6101', status: 200, body: { data: { id: 6101, title: "Desk\nlamp", url: url } })

        expect(read(thread('chat-a')).messages.sole.subject).to have_attributes(title: 'Desk lamp', url: nil), url.inspect
      end
    end

    it 'is one buyer in two chats about two adverts' do
      olx_chat('chat-a', olx_message('1', now - 60), buyer: 5101, advert: 6101)
      olx_chat('chat-b', olx_message('2', now), buyer: 5101, advert: 6102)

      readings = %w[chat-a chat-b].map { |name| read(thread(name)) }

      expect(readings.map { |one| one.buyer.key }).to eq(%w[5101 5101])
      expect(readings.map { |one| one.messages.sole.subject.id }).to eq(%w[6101 6102])
      expect(list('next 0').threads.map { |one| one.buyer.key }).to eq(%w[5101 5101])
    end

    it 'is a buyer by itself where OLX does not name the other side' do
      olx_chat('chat-a', olx_message('1', now), buyer: nil, advert: nil)

      expect(read(thread('chat-a')).buyer).to have_attributes(key: 'chat-a', name: nil)
      expect(read(thread('chat-a')).messages.sole.subject).to be_nil
      expect(list('next 0').threads.sole.buyer.key).to eq('chat-a')
      expect(olx_asked).not_to include(a_string_matching(/users|adverts/))
    end

    it 'does not go on where OLX refuses everything' do
      olx_chat('chat-a', olx_message('1', now), buyer: 5101, advert: 6101)
      { [429, {}] => errors::Throttled, [403, OlxChats::BLOCK_PAGE] => errors::EgressBlocked,
        [401, { error: 'invalid_token' }] => errors::Unauthorized,
        [401, { error: 'invalid_client' }] => errors::Forbidden }.each do |(status, body), error|
        %w[/users/5101 /adverts/6101].each do |path|
          olx_answers.clear
          olx_answers_for(path, status: status, body: body)

          expect { read(thread('chat-a')) }.to raise_error(an_instance_of(error)), "#{path} #{status}"
        end
      end
    end
  end

  # The seller's account wrote to somebody about his advert.
  describe "the seller's own purchase" do
    before { olx_chat('chat-p', olx_message('1', now - 60, 'Is it still for sale?', type: 'sent'), olx_message('2', now), advert: 6900) }

    it 'has no messages for the helpdesk' do
      [404, 403].each do |status|
        olx_answers_for('/adverts/6900', status: status)

        expect(read(thread('chat-p')).to_h).to eq(messages: [], closed: false, buyer: nil, short: false)
      end
      expect(olx_asked).not_to include(a_string_matching(/users/))
    end

    it "is none when the advert is the seller's, or the buyer wrote first" do
      expect(read(thread('chat-p')).messages.size).to eq(2)

      olx_answers_for('/adverts/6900', status: 404)
      olx_chats.first[:messages].unshift(olx_message('0', now - 90, 'Good day'))
      expect(read(thread('chat-p')).messages.size).to eq(3)
    end

    it 'is not decided while OLX does not answer about the advert, or does not show how the chat began' do
      olx_answers_for('/adverts/6900', status: 502)
      expect { read(thread('chat-p')) }.to raise_error(an_instance_of(errors::Unavailable))

      olx_answers_for('/adverts/6900', status: 404)
      olx_chats.first[:total] = 9
      expect { read(thread('chat-p')) }.to raise_error(an_instance_of(errors::InvalidResponse))
    end

    # OLX may have kept only the later part of a buyer's chat.
    it 'is taken for none when OLX never shows how the chat began' do
      olx_answers_for('/adverts/6900', status: 404)
      olx_chats.first[:total] = 9

      reading = read(thread('chat-p', failures: 6))

      expect(reading.messages.map { |one| [one.author, one.subject.id, one.subject.title] }).to eq([[:shop, '6900', nil], [:buyer, '6900', nil]])
    end
  end

  describe '#open_file' do
    let(:url) { "#{OlxChats::PARTNER}/threads/chat-a/messages/7/attachments/0" }

    before { allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34']) }

    def file(ref = url)
      values::RemoteFile.new(name: 'lamp.png', content_type: nil, size: nil, ref: ref)
    end

    def open_file(ref = url)
      adapter.open_file(file(ref), &:read)
    end

    def given(address = url, **)
      stub_request(:get, address).to_return(status: 200, body: 'lamp', headers: { 'Content-Type' => 'application/octet-stream' }, **)
    end

    it 'gives a picture for the access of the account, and asks for no JSON' do
      given

      expect(open_file).to eq('lamp')
      expect(a_request(:get, url).with(headers: { 'Authorization' => 'Bearer olx-access-for-specs', 'Version' => '2.0', 'Accept' => '*/*' }))
        .to have_been_made.once
    end

    it 'shows the access to no other address, whatever it looks like' do
      ['https://files.example/cv/7', 'https://www.olx.ua.files.example/cv/7', 'https://www.olx.ua:8443/cv/7', 'http://www.olx.ua/cv/7',
       'https://olx.ua/cv/7'].each do |address|
        given(address)

        expect(open_file(address)).to eq('lamp')
        plain = a_request(:get, address).with { |asked| asked.headers.keys.grep(/authorization|version/i).empty? }
        expect(plain).to have_been_made.once
      end
    end

    it 'does not take the access along when OLX sends it elsewhere' do
      given('https://files.example/lamp.png')
      stub_request(:get, url).to_return(status: 302, headers: { 'Location' => 'https://files.example/lamp.png' })

      expect(open_file).to eq('lamp')
      expect(a_request(:get, 'https://files.example/lamp.png').with { |asked| asked.headers.keys.none?('Authorization') }).to have_been_made.once
    end

    it 'says whether it may come another time, and nothing of its address' do
      { 404 => errors::NotFound, 502 => errors::Unavailable, 429 => errors::Unavailable, 401 => errors::Unavailable,
        403 => errors::Unavailable }.each do |status, error|
        stub_request(:get, url).to_return(status: status)

        expect { open_file }.to raise_error(an_instance_of(error)) { |raised|
          expect("#{raised.message} #{raised.cause.inspect}").not_to match(/olx-access|attachments|www/)
        }
      end
      stub_request(:get, 'https://files.example/cv/7').to_return(status: 403)
      expect { open_file('https://files.example/cv/7') }.to raise_error(an_instance_of(errors::NotFound))
      [nil, ''].each { |ref| expect { open_file(ref) }.to raise_error(an_instance_of(errors::NotFound)) }
    end

    it 'takes no file over the limit of the installation, no page in its place, and no address that is none' do
      given(body: 'x' * 2.megabytes)
      allow(GlobalConfigService).to receive(:load).and_call_original
      allow(GlobalConfigService).to receive(:load).with('MAXIMUM_FILE_UPLOAD_SIZE', anything).and_return(1)
      expect { open_file }.to raise_error(errors::Refused) { |raised| expect(raised.reason).to eq(:file_too_large) }

      given(headers: { 'Content-Type' => 'text/html' })
      expect { open_file }.to raise_error(an_instance_of(errors::InvalidResponse))
      expect { open_file('lamp.png') }.to raise_error(errors::Refused) { |raised| expect(raised.reason).to eq(:file_address) }
    end
  end
end
