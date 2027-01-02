# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/rozetka_chats')

# How the chats of a shop on Rozetka are read. Every number, name and key is
# made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Rozetka do
  include_context 'with a shop on Rozetka'

  let(:orders) { described_class.feeds(connection).first }
  let(:items) { described_class.feeds(connection).second }
  # Three hours before now, on Rozetka's clock.
  let(:place) { '2026-12-28 09:00:00' }

  before { stub_rozetka_search }

  def list(cursor = nil, feed: orders)
    rozetka.list(feed, cursor: cursor)
  end

  # All pages from a cursor on.
  def pages(cursor = nil, feed: orders)
    found = [list(cursor, feed: feed)]
    found << list(found.last.cursor, feed: feed) until found.last.complete || found.size > 20
    found
  end

  def ids(*pages)
    pages.flatten.flat_map(&:threads).map(&:external_id)
  end

  def read(id = 1, since: started_at, **)
    rozetka.read(rozetka_thread(id, **), since: since)
  end

  # A search as rozetka_chats have it, changed by the block.
  def stub_pages
    stub_request(:get, RozetkaChats::ROZETKA_SEARCH).with(query: hash_including({})).to_return do |request|
      rozetka_success(yield(rozetka_page(Rack::Utils.parse_query(request.uri.query))))
    end
  end

  # So many chats, each with one message, a minute apart; the first is the latest.
  def many_chats(count, from: now, **)
    Array.new(count) { |n| rozetka_chat(n + 1, [rozetka_message(1000 + n, "Text #{n + 1}", from - n.minutes)], **) }
  end

  it_behaves_like 'a marketplace adapter that reads' do
    let(:now) { Time.utc(2026, 12, 28, 10, 0, 0) }
    let(:page_size) { 45 }

    def platform_holds(messages)
      numbered = messages.map.with_index(1) { |one, n| [dialog_id(one[:dialog]).to_i, rozetka_message(n, one[:text], one[:at])] }
      chats = numbered.group_by(&:first).map { |id, rows| rozetka_chat(id, rows.map(&:last), buyer: id + 1) }
      rozetka_chats.replace(chats)
    end

    def dialog_id(word)
      "1#{word.sum}#{word[/\d+\z/]}"
    end

    def platform_answers(how)
      how == :silent ? stub_request(:any, /api-seller/).to_timeout : stub_rozetka(rozetka_answer(how))
    end
  end

  describe '#list' do
    it 'reads both message types every minute' do
      expect(described_class.feeds(connection).reject(&:public).map { |feed| [feed.key, feed.seconds] }).to eq([['orders', 60], ['items', 60]])
    end

    it 'asks for the latest changed chats of its type with their messages, from a day before the last reading' do
      list('2026-12-28 11:30:00')
      list('2026-12-28 11:30:00', feed: items)

      expected = { 'sort' => '-updated', 'page' => '1', 'updated_from' => '2026-12-27' }
      expect(rozetka_searches).to contain_exactly(expected.merge('msgType' => 'orders', 'expand' => 'messages'),
                                                  expected.merge('msgType' => 'items', 'expand' => 'messages,item'))
    end

    it 'gives a chat about an order with all it needs' do
      rozetka_chats << rozetka_chat(1, [rozetka_message(5, 'Where is my lamp?', now - 60), rozetka_message(6, 'It is on its way.', now, sender: 2)])

      expect(list.threads.sole).to have_attributes(site: '', kind: 'chat', external_id: '1', account_id: nil, last_message_at: now)
      expect(list.threads.sole.buyer.to_h).to eq(key: '700', name: 'Buyer 700', phone: nil, attributes: {})
      expect(list.threads.sole.subject.to_h).to eq(type: 'order', id: '100001', title: nil, url: nil)
      expect(list.threads.sole.messages.map { |one| [one.external_id, one.author, one.text, one.written_at] })
        .to eq([['5', :buyer, 'Where is my lamp?', now - 60], ['6', :shop, 'It is on its way.', now]])
    end

    it 'names the product of a question about one, and nothing for a question to the shop, in either list' do
      rozetka_chats << rozetka_chat(1, [rozetka_message(5, 'Is it black?', now)], type: RozetkaChats::PRODUCT)
      rozetka_chats << rozetka_chat(2, [rozetka_message(6, 'Are you open?', now)], type: RozetkaChats::SHOP)
      shown = list(feed: items).threads.index_by(&:external_id)

      expect(shown['1'].subject.to_h).to eq(type: 'product', id: '200001', title: 'Лампа настільна', url: 'https://rozetka.com.ua/ua/200001/p200001/')
      expect(shown['2'].subject).to be_nil
      stub_request(:get, RozetkaChats::ROZETKA_SEARCH).with(query: hash_including({ 'msgType' => 'orders' }))
                                                      .to_return(rozetka_success({ chats: rozetka_chats }))
      expect(list.threads.map { |one| one.subject&.type }).to eq(['product', nil])
    end

    it 'follows no address of a product that is none' do
      rozetka_chats << rozetka_chat(1, [rozetka_message(5, 'Is it black?', now)], type: RozetkaChats::PRODUCT, item: { url: 'javascript:alert(1)' })

      expect(list(feed: items).threads.sole.subject).to have_attributes(title: nil, url: nil)
    end

    it 'gives 21 chats in two pages, and then goes on from the latest of them' do
      rozetka_chats.replace(many_chats(21))
      first, second = pages

      expect([first.complete, second.complete]).to eq([false, true])
      expect(ids(first, second)).to match_array((1..21).map(&:to_s))
      expect(second.cursor).to eq(kyiv(now))
      expect(rozetka_searches.pluck('page')).to eq(%w[1 2])
    end

    it 'loses no chat that moves up between two pages' do
      rozetka_chats.replace(many_chats(45))
      first = list
      travel(30.seconds)
      rozetka_chats[30][:messages] << rozetka_message(2000, 'One more', now + 20)
      rozetka_chats[30][:updated] = kyiv(now + 20)
      rest = pages(first.cursor)
      again = pages(rest.last.cursor)

      expect(ids(first, *rest).uniq).to match_array((1..45).map(&:to_s) - ['31'])
      expect(ids(*again)).to include('31')
    end

    # Three of the second page are on the first by then, which was read already.
    it 'reads the same again when chats went out of the list between two pages: the others moved up' do
      rozetka_chats.replace(many_chats(61))
      first = list(place)
      rozetka_chats.shift(3)
      rest = pages(first.cursor)
      expect((1..61).map(&:to_s) - ids(first, *rest)).to eq(%w[21 22 23])

      # The page after it, where nothing went out any more, does not make up for that.
      expect(rest.map(&:complete)).to eq([false, true])
      expect(rest.last.cursor).to eq(place)
      expect(ids(*pages(place))).to include('21', '22', '23')
    end

    it 'comes to its end while the number of chats goes up and down' do
      rozetka_chats.replace(many_chats(45))
      totals = [45, 44].cycle
      stub_pages { |page| page.deep_merge(_meta: { totalCount: totals.next }) }

      expect(ids(*pages(place)).size).to eq(45)
    end

    it 'does not take an empty page for the end where more are to follow' do
      rozetka_chats.replace(many_chats(45))
      stub_pages { |page| page.dig(:_meta, :currentPage) == 2 ? page.merge(chats: []) : page }
      expect(pages(place).last).to have_attributes(threads: [], complete: true, cursor: place)

      stub_rozetka_search
      expect(ids(*pages(place)).size).to eq(45)
    end

    it 'goes on where a listing was cut, also after a restart, and keeps its place until the end' do
      rozetka_chats.replace(many_chats(45))
      first = list('2026-12-28 09:00:00')
      expect(first).to have_attributes(complete: false, cursor: "2026-12-28 09:00:00|2|#{kyiv(now)}|45")
      second = list(first.cursor)
      expect(second).to have_attributes(complete: false, cursor: "2026-12-28 09:00:00|3|#{kyiv(now)}|45")

      expect(list(second.cursor)).to have_attributes(complete: true, cursor: kyiv(now))
      expect(ids(first, second)).to match_array((1..40).map(&:to_s))
    end

    it 'stops at a page that goes back past the last reading, and five minutes more' do
      rozetka_chats.replace(many_chats(100))
      # The last two chats of the first page are 18 and 19 minutes old.
      expect(pages(kyiv(now - 12.minutes)).size).to eq(1)
      expect(pages(kyiv(now - 13.minutes)).size).to eq(2)
    end

    # The list goes by "the last change", and a chat shows "the time of the last message".
    it 'is not stopped by a chat that changed without a message' do
      rozetka_chats.replace(many_chats(45))
      rozetka_chats[19].merge!(changed: rozetka_chats[19][:updated], updated: kyiv(now - 5.days))

      expect(ids(*pages(kyiv(now - 1.hour))).size).to eq(45)
    end

    it 'takes the first page whole, whatever the times of its chats are' do
      rozetka_chats.replace(many_chats(5, from: now - 3.hours))

      expect(ids(list(kyiv(now)))).to match_array(%w[1 2 3 4 5])
      expect(list(kyiv(now)).cursor).to eq(kyiv(now))
    end

    it 'begins a day before the shop was connected' do
      list

      expect(rozetka_searches.sole['updated_from']).to eq('2026-12-26')
      expect(list('something else').cursor).to eq('2026-12-27 11:00:00')
    end

    it 'keeps its place while nothing comes' do
      expect(list('2026-12-28 09:00:00')).to have_attributes(threads: [], complete: true, cursor: '2026-12-28 09:00:00')
    end

    it 'is not led away by a time that is still to come' do
      rozetka_chats << rozetka_chat(1, [rozetka_message(5, 'Good day', now)], updated: '2027-06-01 10:00:00')

      expect(list.cursor).to eq(kyiv(now))
    end

    # A page after the last one may be the last one again, so nobody could tell where the end is.
    it 'takes the first page alone without the number of pages, and keeps its place where more may follow' do
      stub_pages { |page| page.except(:_meta) }
      rozetka_chats.replace(many_chats(19))
      expect(list(place)).to have_attributes(complete: true, cursor: kyiv(now))

      rozetka_chats.replace(many_chats(45))
      expect(list(place)).to have_attributes(complete: true, cursor: place, threads: have_attributes(size: 20))
      expect(list(kyiv(now - 5.minutes)).cursor).to eq(kyiv(now))
    end

    # What was written before that is not asked for when a dialog begins here,
    # and would be taken for something new in one that has begun.
    it 'brings a month of a chat, and more where the last reading was longer ago' do
      texts = { 'Spring' => 40.days, 'Autumn' => 29.days, 'Now' => 0.days }
      rozetka_chats << rozetka_chat(1, texts.map.with_index(5) { |(text, ago), id| rozetka_message(id, text, now - ago) })
      lists = [place, kyiv(now - 41.days)].map { |cursor| list(cursor).threads.sole }

      expect(lists.map { |one| one.messages.map(&:text) }).to eq([%w[Autumn Now], %w[Spring Autumn Now]])
      expect(lists.map(&:marker).uniq.size).to eq(1)
      expect(read(since: now - 1.year).messages.size).to eq(3)
    end

    # PHP writes a list with a gap in it as an object.
    it 'reads a list that comes as an object' do
      message = rozetka_message(5, 'Good day', now, files: { '1' => rozetka_file(3, 'lamp.png') })
      chat = rozetka_chat(1, [message]).merge(messages: { '2' => message })
      stub_rozetka(rozetka_success({ chats: { '4' => chat }, _meta: { totalCount: 1, pageCount: 1, currentPage: 1, perPage: 20 } }))

      [list.threads.sole.messages, read.messages].each do |messages|
        expect(messages.sole).to have_attributes(text: 'Good day', files: [have_attributes(name: 'lamp.png', ref: '3')])
      end
    end

    it 'passes over what is no chat, and takes one with no messages to be read by itself' do
      broken = rozetka_chat(2, []).except(:messages).merge(updated: '2026-12-28 11:58:00')
      stub_request(:get, RozetkaChats::ROZETKA_SEARCH).with(query: hash_including({}))
                                                      .to_return(rozetka_success({ chats: [nil, 'text', { id: nil }, broken, rozetka_chat(1, [])] }))

      expect(list.threads.map { |one| [one.external_id, one.messages, one.last_message_at] })
        .to eq([['2', nil, Time.utc(2026, 12, 28, 9, 58)], ['1', [], nil]])
      expect(list.threads.map(&:marker)).to all(be_present)
    end

    it 'changes the marker with a new message, of the same second too, and with nothing else' do
      chat = rozetka_chat(1, [rozetka_message(5, 'Good day', now)])
      rozetka_chats << chat
      marker = list.threads.sole.marker
      chat[:read_market] = '2026-12-28 12:00:01.298054'
      chat[:messages][0] = chat[:messages][0].merge(status: 3, read: kyiv(now))
      expect(list.threads.sole.marker).to eq(marker)

      chat[:messages] << rozetka_message(6, 'Hello?', now)
      expect(list.threads.sole.marker).not_to eq(marker)
    end

    it 'has no list of another name' do
      expect { list(feed: orders.with(key: 'deleted')) }.to raise_error(errors::NotFound)
    end
  end

  # 25 October 2026, 04:00 in Kyiv becomes 03:00: at 01:00 in Greenwich.
  describe 'the hour when the clocks go back' do
    let(:now) { Time.utc(2026, 10, 25, 1, 10) }

    it 'loses no chat of it' do
      rozetka_chats << rozetka_chat(1, [rozetka_message(5, 'Before', now - 20.minutes)])
      cursor = pages.last.cursor
      # Later than what the clock shows now: the time of the chat is still to come.
      expect(cursor).to eq('2026-10-25 03:10:00')
      rozetka_chats << rozetka_chat(2, [rozetka_message(6, 'After', now)])

      expect(ids(*pages(cursor))).to include('2')
    end

    it 'reads on through the hour that comes twice' do
      # At 03:40 of the first time, and more than a page of chats at 03:05 to 03:09 of the second.
      late = Array.new(25) { |n| rozetka_chat(n + 1, [rozetka_message(100 + n, 'Hello', now - (n * 10).seconds)]) }
      rozetka_chats.replace(late)

      expect(ids(*pages('2026-10-25 03:40:00')).uniq.size).to eq(25)
    end

    it 'takes a time that is there twice for the later one, unless that is still to come' do
      rozetka_chats << rozetka_chat(1, [rozetka_message(5, 'First', '2026-10-25 03:05:00'), rozetka_message(6, 'Second', '2026-10-25 03:50:00')])

      expect(read(since: now - 1.day).messages.to_h { |one| [one.text, one.written_at] })
        .to eq('First' => Time.utc(2026, 10, 25, 1, 5), 'Second' => Time.utc(2026, 10, 25, 0, 50))
    end
  end

  describe '#read' do
    before do
      messages = [rozetka_message(5, 'Before', now - 61), rozetka_message(6, 'Then', now - 60), rozetka_message(7, 'After', now)]
      rozetka_chats << rozetka_chat(1, messages)
    end

    it 'gives what was written since a time, that second included' do
      reading = read(since: now - 60 + 0.7)

      expect(reading.messages.map(&:text)).to eq(%w[Then After])
      expect(reading).to have_attributes(closed: false, buyer: have_attributes(key: '700', name: 'Buyer 700'))
    end

    # Opening a chat marks it as read in the seller's cabinet.
    it 'searches for the chat, and opens none' do
      read

      expect(rozetka_searches).to eq([{ 'msgType' => 'orders', 'sort' => '-updated', 'page' => '1', 'expand' => 'messages', 'id' => '1' }])
      expect(a_request(:any, %r{/messages/\d})).not_to have_been_made
    end

    it 'looks in the list it is likely in, and then in the other' do
      rozetka_chats << rozetka_chat(2, [rozetka_message(8, 'Is it black?', now)], type: RozetkaChats::PRODUCT)

      { 'order' => %w[orders items], 'product' => %w[items], nil => %w[items] }.each do |type, asked|
        rozetka_searches.clear
        expect(read(2, subject_type: type).messages.map(&:text)).to eq(['Is it black?'])
        expect(rozetka_searches.pluck('msgType')).to eq(asked)
      end
    end

    # Between the list and the reading, or while a reply waits for its verdict.
    it 'finds a chat the seller has put away meanwhile' do
      rozetka_chats << rozetka_chat(2, [rozetka_message(8, 'Is it black?', now)], type: RozetkaChats::PRODUCT, trash_market: 1)

      expect(list(feed: items).threads).to be_empty
      expect(read(2, subject_type: 'product').messages.map(&:text)).to eq(['Is it black?'])
    end

    it 'says that a chat is not there after all lists' do
      expect { read(3) }.to raise_error(errors::NotFound)
      expect(rozetka_searches.pluck('msgType')).to eq(%w[orders items deleted])

      rozetka_searches.clear
      stub_rozetka(rozetka_failure(1019))
      expect { read }.to raise_error(errors::NotFound)
      expect(rozetka_searches.pluck('msgType')).to eq(%w[orders items deleted])
    end

    it 'lets no other chat in, whatever Rozetka answers' do
      stub_rozetka(rozetka_success({ chats: [rozetka_chat(2, [rozetka_message(8, 'Of another', now)])] }))

      expect { read }.to raise_error(errors::NotFound)
    end

    it 'does not take a chat without its messages for an empty one' do
      stub_rozetka(rozetka_success({ chats: [rozetka_chat(1, []).except(:messages)] }))

      expect { read }.to raise_error(errors::InvalidResponse)
    end
  end
end
