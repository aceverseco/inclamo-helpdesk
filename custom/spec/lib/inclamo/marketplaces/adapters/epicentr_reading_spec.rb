# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/epicentr_orders')

# How the orders of a shop on Epicentr and their comments are read. Every
# number, name and token is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Epicentr do
  include_context 'with no marketplace calls counted'
  include EpicentrOrders

  let(:now) { Time.utc(2026, 12, 28, 12, 0, 0) }
  let(:started_at) { now - 2.minutes }
  let(:connection) do
    build(:inclamo_marketplace_connection, platform: 'epicentr', credentials: { 'token' => 'mp_token-for-specs' }, started_at: started_at)
  end
  let(:feed) { described_class.feeds(connection).first }
  let(:errors) { Inclamo::Marketplaces::Error }

  before do
    travel_to(now)
    stub_epicentr
  end

  def adapter
    Inclamo::Marketplaces.adapter(connection, purpose: :poll)
  end

  # One reading as the engine makes it: pages from the cursor on, until one says
  # that it was the last.
  def reading(cursor = nil)
    pages = []
    loop do
      pages << adapter.list(feed, cursor: pages.last&.cursor || cursor)
      return pages if pages.last.complete
      raise 'the list has no end' if pages.size > 50
    end
  end

  # So many orders, the first of them the newest, an hour apart.
  def orders(count, **)
    epicentr_orders.concat(Array.new(count) { |n| epicentr_order(n + 1, now - 1.hour - n.hours, **) })
  end

  def comments(count)
    Array.new(count) { |n| epicentr_comment("Text #{n}", now - 1.hour + n) }
  end

  def shown(pages)
    Array(pages).flat_map(&:threads).map { |thread| thread.external_id[/\d+\z/].to_i }
  end

  # The cursor after the first reading.
  def settled
    reading.last.cursor.tap { epicentr_asked.clear }
  end

  # Whether the last page names itself as the next one or an empty page behind it.
  %i[same empty].each do |last_next|
    describe "where the last page names the #{last_next} one" do
      before { epicentr_settings[:last_next] = last_next }

      it_behaves_like 'a marketplace adapter that reads' do
        let(:page_size) { 230 }
        let(:told_at) { all(be >= now) }

        def platform_holds(messages)
          dialogs = messages.group_by { |one| one[:dialog] }
          epicentr_orders.replace(dialogs.map.with_index do |(word, told), n|
            comments = told.map { |one| epicentr_comment(one[:text], one[:at]) }
            epicentr_order(n, now - 3.hours + n, id: dialog_id(word), updatedAt: epicentr_time(told.pluck(:at).max), comments: comments)
          end)
        end

        def dialog_id(word)
          epicentr_id((word.sum * 1000) + word[/\d+\z/].to_i)
        end

        def platform_answers(how)
          epicentr_refuses(how)
        end
      end
    end
  end

  describe '#list' do
    it 'asks for a hundred orders of the last 60 days, the newest first' do
      reading

      expect(epicentr_asked).to eq([{ 'filter[createdAt][from]' => '2026-10-29', 'sort[]' => '-createdAt', 'limit' => '100' }])
    end

    it 'makes a dialog of an order with comments, and none of one with only a note of its buyer' do
      epicentr_orders.push(epicentr_order(1, now - 2.days, comments: comments(3)), epicentr_order(2, now - 1.day))

      page = reading.sole

      expect(page.threads.sole).to have_attributes(
        site: '', kind: 'order_comments', external_id: epicentr_id(1), marker: '3', buyer: nil, account_id: EpicentrOrders::COMPANY, messages: nil,
        subject: have_attributes(type: 'order', id: '1000000001', title: nil, url: nil)
      )
    end

    it 'keeps nothing of the buyer: no name, phone, email, address or note' do
      orders(3, comments: comments(1), comment: 'Call Pat after six')

      pages = reading

      expect(pages.flat_map(&:threads).size).to eq(3)
      EpicentrOrders::BUYERS.each { |word| expect(pages.inspect).not_to include(word) }
    end

    it 'changes the marker with the number of comments' do
      orders(1, comments: comments(1))
      first = reading.last
      epicentr_orders.first[:comments] << epicentr_comment('Later', now)

      expect([first, *reading(first.cursor)].flat_map(&:threads).map(&:marker)).to eq(%w[1 2])
    end

    describe 'the first reading' do
      { 0 => 1, 100 => 1, 101 => 2, 250 => 3 }.each do |count, calls|
        it "goes through all of #{count} orders in #{calls} calls" do
          orders(count, comments: comments(1))

          pages = reading

          expect(shown(pages)).to eq((1..count).to_a)
          expect(pages.map(&:complete)).to eq(Array.new(calls) { |n| n == calls - 1 })
          expect(epicentr_asked.size).to eq(calls)
        end
      end

      it 'goes by what is named next where a page is smaller than asked for' do
        epicentr_settings[:page] = 25
        orders(60, comments: comments(1))

        expect(shown(reading)).to eq((1..60).to_a)
        expect(epicentr_asked.size).to eq(3)
      end

      { 'itself' => :same, 'a page without orders' => :empty, 'null' => nil, 'nothing' => :missing }.each do |named, last_next|
        it "ends where the last page names #{named} as the next" do
          epicentr_settings[:last_next] = last_next
          orders(101, comments: comments(1))

          expect(shown(reading)).to eq((1..101).to_a)
          expect(epicentr_asked.size).to eq(last_next == :empty ? 3 : 2)
        end
      end

      it 'has an order that moved to the next page meanwhile on both, and misses none' do
        orders(150, comments: comments(1))
        first = adapter.list(feed, cursor: nil)
        # Pages counted by places instead of by keys: the hundredth order is the hundred and first now.
        allow(self).to receive(:epicentr_page).and_wrap_original do |original, query|
          original.call(query.merge('cursor' => epicentr_cursor(epicentr_orders[98])))
        end

        second = adapter.list(feed, cursor: first.cursor)

        expect(shown([first, second]).tally.select { |_order, times| times > 1 }.keys).to eq([100])
        expect(shown([first, second]).uniq).to match_array(1..150)
      end

      it 'shows an order once that stands twice on a page' do
        orders(2, comments: comments(1))
        epicentr_orders << epicentr_orders.first

        expect(shown(reading)).to eq([1, 2])
      end

      # A comment may have been written since the shop was connected, and the times of
      # an order do not tell.
      it 'has every order with comments looked into, whatever its own times are' do
        epicentr_orders.push(epicentr_order(1, now - 3.days, comments: comments(1), updatedAt: epicentr_time(now - 2.days)),
                             epicentr_order(2, now, comments: comments(1), updatedAt: nil),
                             epicentr_order(3, now, comments: comments(1), updatedAt: 'yesterday', createdAt: '2026-12-20 soon'),
                             epicentr_order(4, now - 1.day))

        times = reading.flat_map(&:threads).to_h { |thread| [thread.external_id[-1].to_i, thread.last_message_at] }

        expect(times).to eq(1 => now, 2 => now, 3 => now)
      end

      it 'goes on from where it stopped, with the days it began with, also over midnight' do
        orders(250, comments: comments(1))
        travel_to(now.end_of_day - 30.seconds)
        first = adapter.list(feed, cursor: nil)
        travel(1.minute)

        reading(first.cursor)

        expect(epicentr_asked.pluck('filter[createdAt][from]')).to eq(['2026-10-29'] * 3)
        expect(epicentr_asked.pluck('cursor').compact.size).to eq(2)
      end
    end

    describe 'a later reading' do
      it 'is one call for up to a hundred orders, and two for more' do
        orders(100)
        cursor = settled
        reading(cursor)
        expect(epicentr_asked.size).to eq(1)

        orders(1)
        epicentr_orders.last.merge!(id: epicentr_id(101), createdAt: epicentr_time(now - 200.hours))
        epicentr_asked.clear
        reading(cursor)
        expect(epicentr_asked.size).to eq(2)
      end

      it 'has the newest orders each time, and of the others one page in turn' do
        orders(350, comments: comments(1))
        cursor = settled

        seen = Array.new(4) do
          pages = reading(cursor)
          cursor = pages.last.cursor
          shown(pages).each_slice(100).map(&:first)
        end

        expect(seen).to eq([[1, 101], [1, 201], [1, 301], [1, 101]])
      end

      it 'finds a comment on the oldest of 250 orders within three readings of two calls each' do
        orders(250)
        cursor = settled
        reading(cursor).last.cursor.tap { |later| cursor = later }
        epicentr_orders.last[:comments] << epicentr_comment('Is it ready?', now)
        epicentr_asked.clear

        found = Array.new(3) do
          pages = reading(cursor)
          cursor = pages.last.cursor
          shown(pages)
        end

        expect(found.flatten).to include(250)
        expect(epicentr_asked.size).to be <= 6
      end

      it 'loses no order of the others while new ones come in' do
        orders(300, comments: comments(1))
        cursor = settled
        seen = []

        3.times do |turn|
          pages = reading(cursor)
          cursor = pages.last.cursor
          seen.concat(shown(pages))
          epicentr_orders.unshift(*Array.new(30) { |n| epicentr_order(1000 + (turn * 100) + n, now + (turn * 40) + n, comments: comments(1)) })
        end

        expect(seen).to include(*(1..300))
      end

      it 'asks for a page of the others with the day it was named for, also after midnight' do
        orders(350, comments: comments(1))
        travel_to(now.end_of_day - 1.minute)
        cursor = reading(settled).last.cursor
        epicentr_asked.clear
        travel(5.minutes)

        reading(cursor)

        days = epicentr_asked.map { |asked| [asked['filter[createdAt][from]'], asked.key?('cursor')] }
        expect(days).to eq([['2026-10-30', false], ['2026-10-29', true]])
      end

      it 'does not say when the last comment was written, because Epicentr does not' do
        orders(1, comments: comments(1), updatedAt: epicentr_time(now - 20.days))

        expect(reading(settled).sole.threads.sole.last_message_at).to be_nil
      end

      it 'begins the turn anew the next time when Epicentr no longer knows its page' do
        orders(350, comments: comments(1))
        cursor = reading(settled).last.cursor
        epicentr_asked.clear
        [400, 404].each do |status|
          stub_request(:get, EpicentrOrders::ORDERS_URL).with(query: hash_including('cursor' => JSON.parse(cursor)['page']))
                                                        .to_return(status: status, body: { code: status, message: 'cursor' }.to_json)

          pages = reading(cursor)
          expect(pages.size).to eq(2)
          expect([pages, reading(pages.last.cursor)].map { |one| shown(one).each_slice(100).map(&:first) }).to eq([[1], [1, 101]]), "for #{status}"
        end
      end

      it 'fails when Epicentr refuses the page it has just named, and does not go round for ever' do
        orders(150, comments: comments(1))
        newest = adapter.list(feed, cursor: settled)
        stub_request(:get, EpicentrOrders::ORDERS_URL).with(query: hash_including('cursor')).to_return(status: 400, body: '{}')

        expect(newest.complete).to be(false)
        expect { adapter.list(feed, cursor: newest.cursor) }.to raise_error(errors::Refused)
      end

      it 'looks at the newest orders again after a page of the others has failed' do
        orders(350, comments: comments(1))
        cursor = reading(settled).last.cursor
        page = JSON.parse(cursor)['page']
        stub_request(:get, EpicentrOrders::ORDERS_URL).with(query: hash_including('cursor' => page)).to_return(status: 500)
        stopped = adapter.list(feed, cursor: cursor)
        expect { adapter.list(feed, cursor: stopped.cursor) }.to raise_error(errors::Unavailable)

        travel(9.minutes)
        again = adapter.list(feed, cursor: stopped.cursor)

        expect(shown([again]).first).to eq(1)
        expect(JSON.parse(again.cursor)).to include('step' => 'older', 'page' => page, 'begins' => false)
      end
    end

    it 'begins with everything where the cursor cannot be read' do
      orders(101, comments: comments(1))

      ['', 'nonsense', '[]', '{}', '{"step":"other"}', '7'].each do |cursor|
        expect(shown(reading(cursor))).to eq((1..101).to_a), "for #{cursor.inspect}"
      end
    end

    it 'passes over what is no order, and does not take an answer without any for one' do
      orders(1, comments: comments(1))
      epicentr_orders.push(epicentr_order(2, now - 9.days, commentsCount: nil), epicentr_order(3, now - 9.days, commentsCount: '2'))
      expect(shown(reading)).to eq([1, 3])

      [[1, 'text', nil], [{ id: 'x' }], [{ commentsCount: 2 }]].each do |items|
        stub_request(:get, EpicentrOrders::ORDERS_URL).with(query: hash_including({})).to_return(status: 200, body: { items: items }.to_json)
        expect { adapter.list(feed, cursor: nil) }.to raise_error(errors::InvalidResponse), "for #{items.inspect}"
      end
    end
  end

  describe '#read' do
    let(:thread) { epicentr_thread }
    let(:written) { epicentr_orders.first[:comments] }

    before { epicentr_orders << epicentr_order(1, now - 5.days) }

    def read(since: now - 30.days)
      adapter.read(thread, since: since)
    end

    it 'gives a comment with its author, whose side is not known, and its time in UTC' do
      written << epicentr_comment("Good day.\nIs it ready?", now - 1.hour)

      expect(read).to have_attributes(closed: false, buyer: nil)
      expect(read.messages.sole).to have_attributes(author: :platform, author_id: '42', author_name: 'Olena Operator', label: nil, files: [],
                                                    text: "Good day.\nIs it ready?", written_at: now - 1.hour, external_id: match(/\A\h{64}\z/))
      expect(read.inspect).not_to include('olena.jpg')
    end

    { 24 => 1, 25 => 2, 26 => 2, 100 => 2, 101 => 2, 230 => 4 }.each do |count, calls|
      it "gives #{count} comments once each, in #{calls} calls" do
        written.concat(comments(count))

        messages = read.messages

        expect(messages.map(&:text)).to eq(written.pluck(:content))
        expect(messages.map(&:external_id).uniq.size).to eq(count)
        expect(epicentr_asked.size).to eq(calls)
      end
    end

    it 'gives them all where Epicentr answers with fewer than asked for' do
      epicentr_settings[:page] = 25
      written.concat(comments(101))

      expect(read.messages.map(&:text)).to eq(written.pluck(:content))
    end

    it 'puts them in the order they were written, those of one second too' do
      written.concat(comments(5)).push(epicentr_comment('And', now), epicentr_comment('one more', now))
      told = written.pluck(:content)
      expect(read.messages.map(&:text)).to eq(told)

      written.reverse!
      expect(read.messages.map(&:text)).to eq(told)

      written.rotate!(3)
      expect(read.messages.map(&:text)).to start_with(told.first(5))
    end

    it 'gives those from a second on, that second included' do
      written.push(epicentr_comment('Before', now - 61), epicentr_comment('Then', now - 60), epicentr_comment('After', now - 5))

      expect(read(since: now - 60 + 0.7).messages.map(&:text)).to eq(%w[Then After])
    end

    it 'tells two equal comments of one second apart, and names each the same however much is asked for' do
      written.push(epicentr_comment('Hello', now - 90), epicentr_comment('Yes', now - 60), epicentr_comment('Yes', now - 60))
      names = read.messages.map(&:external_id)
      expect(names.uniq.size).to eq(3)

      expect(read(since: now - 60).messages.map(&:external_id)).to eq(names.last(2))
      expect(read(since: now - 59).messages).to be_empty
      written << epicentr_comment('Yes', now - 10)
      expect(read.messages.map(&:external_id)).to start_with(names)
      expect(read.messages.map(&:external_id).uniq.size).to eq(4)
    end

    it 'names a comment by author, second and text, and not by how its time is written' do
      written << epicentr_comment('Yes', now)
      name = -> { read.messages.sole.external_id }
      first = name.call

      written.first[:createdAt] = '2026-12-28T12:00:00.000Z'
      written.first[:firstName] = 'Olha'
      expect(name.call).to eq(first)
      [{ userId: '43' }, { content: 'yes' }, { createdAt: '2026-12-28T12:00:01+00:00' }].each do |change|
        written.replace([epicentr_comment('Yes', now, **change)])
        expect(name.call).not_to eq(first), "for #{change}"
      end
    end

    it 'does not take one comment for two when another is written between two pages' do
      written.concat(comments(120).reverse)
      allow(self).to receive(:epicentr_answer).and_wrap_original do |original, request, &answer|
        original.call(request, &answer).tap { written.unshift(epicentr_comment('Between', now)) if epicentr_asked.size == 1 }
      end

      expect { read }.to raise_error(an_instance_of(errors::Unavailable), /moved while they were read/)
      expect(read.messages.map(&:text)).to eq(written.pluck(:content).reverse)
    end

    it 'keeps a comment that lacks something, in its place' do
      written.push(epicentr_comment('First', now - 60), epicentr_comment('', now - 50),
                   epicentr_comment('Nobody', now - 40, userId: nil, firstName: nil, lastName: nil),
                   epicentr_comment("Null\u0000", now - 30, userId: 7), 'text')

      expect(read.messages.map { |message| [message.text, message.written_at, message.author_id, message.author_name] })
        .to eq([['First', now - 60, '42', 'Olena Operator'], [nil, now - 50, '42', 'Olena Operator'], ['Nobody', now - 40, nil, nil],
                ['Null', now - 30, '7', 'Olena Operator']])
      expect(read.messages.map(&:external_id)).to eq(read.messages.map(&:external_id).uniq)
      expect(read.messages.map(&:unreadable)).to all(be(false))
    end

    it 'says of a comment without a text or a time that it makes no sense, and keeps its place' do
      written.push(epicentr_comment('First', now - 60), epicentr_comment('No time', now, createdAt: 'soon'),
                   epicentr_comment(nil, now - 50), epicentr_comment({ html: 'x' }, now - 40), epicentr_comment('Last', now - 30))

      messages = read.messages

      expect(messages.map(&:unreadable)).to eq([false, true, true, true, false])
      expect(messages.map(&:written_at)).to eq([now - 60, now - 60, now - 50, now - 40, now - 30])
      expect(messages.select(&:unreadable)).to all(have_attributes(author: :system, text: nil, from_shop?: false))
      expect(messages.map(&:external_id).uniq.size).to eq(5)
    end

    # [counted, counted when it was last read, failed tries] => how many more.
    { ['3', nil, 0] => 3, ['3', '1', 0] => 2, ['3', '2', 0] => 1, ['3', '1', 1] => false, ['2', '1', 0] => false,
      ['3', '3', 0] => false, ['3', '4', 0] => false, [nil, nil, 0] => false }.each do |(seen, before, failures), more|
      it "says #{more || 'nothing'} of an order with two comments, #{seen.inspect} counted, #{before.inspect} before, after #{failures} failures" do
        written.concat(comments(2))

        reading = adapter.read(epicentr_thread(seen: seen, read: before, failures: failures), since: now - 1.day)

        expect(reading.short).to eq(more)
        expect(reading.messages.size).to eq(2)
      end
    end

    it 'says that an order is gone' do
      epicentr_orders.clear

      expect { read }.to raise_error(an_instance_of(errors::NotFound))
    end

    it 'does not take JSON of another form for comments' do
      [{ total: 0 }, { items: 'none' }, []].each do |answer|
        stub_request(:get, EpicentrOrders::COMMENTS_URL).to_return(status: 200, body: answer.to_json)

        expect { read }.to raise_error(errors::InvalidResponse), "for #{answer.inspect}"
      end
    end

    it 'asks for nothing but the order it was given' do
      thread.external_id = '../orders?x=1'
      call = stub_request(:get, %r{/v2/oms/orders/\.\.%2Forders%3Fx(?:=|%3D)1/comments}).to_return(status: 404, body: '{}')

      expect { read }.to raise_error(errors::NotFound)
      expect(call).to have_been_requested.once
    end
  end
end
