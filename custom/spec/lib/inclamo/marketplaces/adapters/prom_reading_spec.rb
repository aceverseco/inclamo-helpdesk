# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/prom_history')

# How the dialogs of a shop on Prom are read. Every number, name and key is
# made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Prom do
  include_context 'with no marketplace calls counted'
  include PromHistory

  let(:started_at) { Time.utc(2026, 12, 28, 10, 0, 0) }
  let(:connection) do
    build(:inclamo_marketplace_connection, platform: 'prom', credentials: { 'token' => 'prom-key-for-specs' }, started_at: started_at)
  end
  let(:feed) { described_class.feeds(connection).first }
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:thread) { build(:inclamo_marketplace_thread, connection: connection, site: 'prom', external_id: '11_500_buyer') }

  def adapter
    Inclamo::Marketplaces.adapter(connection, purpose: :poll)
  end

  def list(cursor = nil)
    adapter.list(feed, cursor: cursor)
  end

  # All pages from a cursor on.
  def pages(cursor = nil)
    found = [list(cursor)]
    found << list(found.last.cursor) until found.last.complete || found.size > 20
    found
  end

  def read(since: started_at)
    adapter.read(thread, since: since)
  end

  def at(seconds)
    started_at + seconds
  end

  it_behaves_like 'a marketplace adapter that reads' do
    let(:page_size) { 230 }

    before { stub_prom_history }

    def platform_holds(messages)
      prom_messages.replace(messages.map.with_index(1) { |one, n| prom_message(n, one[:at], room_ident: dialog_id(one[:dialog]), body: one[:text]) })
    end

    def dialog_id(word)
      "#{word.sum}#{word[/\d+\z/]}_500_buyer"
    end

    def platform_answers(how)
      answer = { wrong_key: { status: 401 }, no_right: { status: 403 }, throttled: { status: 429 }, broken: { status: 500 },
                 nonsense: { status: 200, body: '<html>Sign in</html>' } }[how]
      stub = stub_request(:get, PromHistory::HISTORY_URL).with(query: hash_including({}))
      answer ? stub.to_return(answer) : stub.to_timeout
    end
  end

  describe '#list' do
    before { stub_prom_history }

    it 'begins where the shop was connected, with the key and the oldest first' do
      list

      expect(prom_asked).to eq([{ 'project' => 'promua', 'date_from' => '2026-12-28T09:59:59', 'sort' => 'asc', 'limit' => '100', 'offset' => '0' }])
      expect(a_request(:get, PromHistory::HISTORY_URL).with(query: hash_including({}), headers: { 'Authorization' => 'Bearer prom-key-for-specs' }))
        .to have_been_made.once
    end

    it 'brings the dialogs with what was written in them, in one call' do
      prom_messages.push(prom_message(1, at(5)), prom_message(2, at(9), room_ident: '12_500_buyer', user_name: 'Kim Example'), prom_message(3, at(9)))

      page = list

      expect(page.threads.map { |one| [one.external_id, one.marker, one.last_message_at, one.messages.map(&:text)] })
        .to eq([['11_500_buyer', '3', at(9), ['Text 1', 'Text 3']], ['12_500_buyer', '2', at(9), ['Text 2']]])
      expect(page.threads.first.buyer).to have_attributes(key: '11', name: 'Pat Example', phone: '+15005550101')
      expect(page.complete).to be(true)
      expect(prom_asked.size).to eq(1)
    end

    it 'goes on a little before what it has read, and never before the shop was connected' do
      list('2026-12-28T12:00:00')
      list('2026-12-28T10:03:00')

      expect(prom_asked.pluck('date_from')).to eq(%w[2026-12-28T11:55:00 2026-12-28T09:59:59])
    end

    it 'keeps the place it has read up to: the last message, and without one where it was' do
      travel_to(at(1.hour))
      prom_messages << prom_message(1, at(300))
      expect(list.cursor).to eq('2026-12-28T10:05:00')

      prom_messages.clear
      expect(list('2026-12-28T10:05:00').cursor).to eq('2026-12-28T10:05:00')
      expect(list.cursor).to eq('2026-12-28T10:00:00')
    end

    it 'is not led into the future by a message from there' do
      travel_to(at(60))
      prom_messages << prom_message(1, at(1.year))

      expect(list.cursor).to eq('2026-12-28T10:01:00')
    end

    it 'has more behind a page of a hundred, and loses nothing where a second is cut in the middle' do
      # The hundredth message is one of six in a second, and Prom puts them in another order each time.
      times = Array.new(97) { |n| at(n) } + ([at(97)] * 6) + Array.new(50) { |n| at(98 + n) }
      times.each.with_index(1) { |time, id| prom_messages << prom_message(id, time) }
      allow(self).to receive(:prom_page).and_wrap_original do |original, query|
        original.call(query.merge('limit' => 1000, 'offset' => 0)).group_by { |one| one[:date_sent] }.values
                .flat_map { |same| prom_asked.size.odd? ? same : same.reverse }.drop(query['offset'].to_i).first(query['limit'].to_i)
      end

      found = pages

      expect(found.map(&:complete)).to eq([false, true])
      expect(found.flat_map { |page| page.threads.flat_map(&:messages) }.map(&:external_id).uniq).to match_array((1..153).map(&:to_s))
    end

    it 'counts through a second that fills whole pages' do
      (1..250).each { |id| prom_messages << prom_message(id, at(5)) }
      prom_messages << prom_message(251, at(6))

      found = pages

      expect(found.flat_map { |page| page.threads.flat_map(&:messages) }.map(&:external_id).uniq.size).to eq(251)
      expect(found.last.cursor).to eq('2026-12-28T10:00:06')
    end

    it 'changes the marker also when an earlier message turns up later, and not when nothing did' do
      prom_messages << prom_message(5, at(50))
      first = list.threads.first.marker
      expect(list(list.cursor).threads.first.marker).to eq(first)

      prom_messages << prom_message(6, at(40))
      expect(list.threads.first.marker).not_to eq(first)
    end

    it 'does not know another project than its own' do
      other = Inclamo::Marketplaces::Values::Feed.new(key: 'no-such-site', seconds: 30)

      expect { adapter.list(other, cursor: nil) }.to raise_error(errors::NotFound)
    end

    it 'leaves out what is not a message of a dialog' do
      prom_messages.push(prom_message(1, at(1), room_ident: nil), prom_message(2, at(2)))
      shown = [nil, 'text', 5, *prom_page({ 'limit' => 100 })]
      allow(self).to receive(:prom_page).and_return(shown)

      expect(list.threads.map { |one| [one.external_id, one.messages.size] }).to eq([['11_500_buyer', 1]])
    end
  end

  describe '#read' do
    before { stub_prom_history }

    it 'asks for the one dialog from a second before' do
      read(since: at(60))

      expect(prom_asked).to eq([{ 'project' => 'promua', 'date_from' => '2026-12-28T10:00:59', 'sort' => 'asc', 'limit' => '100', 'offset' => '0',
                                  'room_ident' => '11_500_buyer' }])
    end

    it 'reads all pages, each message once' do
      (1..230).each { |id| prom_messages << prom_message(id, at(id / 7)) }

      expect(read.messages.map(&:external_id)).to eq((1..230).map(&:to_s))
    end

    it 'does not go round when Prom does not page as it is asked' do
      allow(self).to receive(:prom_page).and_return(Array.new(100) { |n| prom_message(n, at(5)) })

      expect(read.messages.size).to eq(100)
      expect(prom_asked.size).to eq(3)
    end

    it 'counts through a second that fills whole pages, and goes on after it' do
      (1..250).each { |id| prom_messages << prom_message(id, at(5)) }
      prom_messages << prom_message(251, at(6))

      expect(read.messages.map(&:external_id)).to eq((1..251).map(&:to_s))
    end

    it 'takes no message of another dialog, whatever Prom answers' do
      allow(self).to receive(:prom_page).and_return([prom_message(1, at(5)), prom_message(2, at(6), room_ident: '12_500_buyer')])

      expect(read.messages.map(&:external_id)).to eq(['1'])
    end
  end

  describe 'an entry' do
    before { stub_prom_history }

    def entry(**fields)
      prom_messages.replace([prom_message(7, at(5), **fields)])
      read.messages.first
    end

    it 'is somebody\'s words, on the side Prom names' do
      expect(entry).to have_attributes(author: :buyer, text: 'Text 7', label: nil, written_at: at(5), unreadable: false)
      expect(entry(is_sender: true)).to have_attributes(author: :shop)
      expect(entry(body: "One\n\ntwo\u0000")).to have_attributes(text: "One\n\ntwo")
    end

    it 'may be files without a word' do
      file = { attachment_url: 'https://images.example/lamp.png', attachment_size: 2048, attachment_name: 'lamp.png', attachment_uid: 'u1',
               attachment_mime_type: 'image/png' }

      message = entry(type: 'attachment', body: nil, attachments: [file, 'text', { attachment_size: 'big' }])

      expect(message).to have_attributes(text: nil, label: nil, author: :buyer)
      expect(message.files.map(&:to_h)).to eq([{ name: 'lamp.png', content_type: 'image/png', size: 2048, ref: 'https://images.example/lamp.png' },
                                               { name: 'file', content_type: nil, size: nil, ref: nil }])
    end

    it 'gets a line of ours for a type nobody knows and for nothing at all, and is not the buyer\'s then' do
      [{ type: 'notification' }, { type: 'system', body: 'Order paid' }, { type: 'sticker' }, { body: nil }, { body: ' ' }].each do |fields|
        expect(entry(**fields)).to have_attributes(author: :system, label: 'inclamo.marketplaces.messages.unknown', unreadable: false), fields.inspect
      end
      %w[en uk].each { |locale| expect(I18n.t(entry(type: 'sticker').label, platform: 'Prom.ua', locale: locale)).to include('Prom.ua') }
    end

    it 'is unreadable where a field is missing that it cannot do without, and keeps its place and its name' do
      [{ date_sent: :none }, { date_sent: 'yesterday' }, { date_sent: 5 }, { type: :none }, { is_sender: :none }, { is_sender: 'yes' },
       { body: { text: 'Good day' } }, { attachments: 'lamp.png' }].each do |fields|
        allow(self).to receive(:prom_page).and_return([prom_message(6, at(4)), prom_message(7, at(5), **fields), prom_message(8, at(6))])

        messages = read.messages

        expect(messages.map(&:external_id)).to eq(%w[6 7 8]), fields.inspect
        expect(messages.map(&:unreadable)).to eq([false, true, false]), fields.inspect
        expect(messages.second).to have_attributes(author: :system, text: nil, files: [])
      end
    end

    it 'is as new as the message after it where its own time cannot be read, and of now after the last one' do
      now = Time.utc(2026, 12, 28, 12, 0, 0)
      timeless = [prom_message(6, at(4), date_sent: 'yesterday'), prom_message(7, at(5), date_sent: :none)]
      allow(self).to receive(:prom_page).and_return([*timeless, prom_message(8, at(6)), prom_message(9, at(7), date_sent: 5)])

      messages = travel_to(now) { read(since: started_at - 30.days).messages }

      expect(messages.map { |one| [one.external_id, one.written_at] }).to eq([['6', at(6)], ['7', at(6)], ['8', at(6)], ['9', now]])
    end

    it 'has a name of its own without a number, the same one each time' do
      first = entry(id: :none)
      again = entry(id: :none, status: 'read')

      expect(first).to have_attributes(unreadable: true, external_id: start_with('?'))
      expect(again.external_id).to eq(first.external_id)
      expect(entry(id: :none, body: 'Another').external_id).not_to eq(first.external_id)
    end

    it 'has a name of ours, the same one each time, where its own is longer than can be kept' do
      long = entry(id: 'x' * 300)

      expect(long).to have_attributes(unreadable: false, text: 'Text 7', external_id: match(/\A\?\h{32}\z/))
      expect(entry(id: 'x' * 300, body: 'Corrected').external_id).to eq(long.external_id)
      expect(entry(id: "#{'x' * 299}y").external_id).not_to eq(long.external_id)
      expect(entry(id: 7 * (10**299)).external_id).to start_with('?')
      expect(entry(context_item_type: 'order', context_item_id: '9' * 300)).to have_attributes(subject: nil, unreadable: false)
    end

    it 'may be the card of an order or a product, which goes with the message after it' do
      prom_messages.push(prom_message(1, at(1), type: 'context', body: nil, context_item_type: 'order', context_item_id: 900),
                         prom_message(2, at(2)), prom_message(3, at(3)),
                         prom_message(4, at(4), context_item_type: 'product', context_item_id: '55'))

      messages = read.messages

      expect(messages.map(&:external_id)).to eq(%w[2 3 4])
      expect(messages.map { |one| one.subject&.to_h }).to eq(
        [{ type: 'order', id: '900', title: nil, url: 'https://my.prom.ua/cms/order/edit/900' }, nil,
         { type: 'product', id: '55', title: nil, url: nil }]
      )
      expect(list.threads.first.subject.id).to eq('55')
    end

    it 'gives the name and the phone of the buyer only from the buyer\'s own messages' do
      prom_messages.push(prom_message(1, at(1)), prom_message(2, at(2), is_sender: true, user_name: 'Manager', user_phone: '+15005550199'),
                         prom_message(3, at(3), type: 'system', user_name: 'Prom', user_phone: nil))
      expect(read.buyer).to have_attributes(key: '11', name: 'Pat Example', phone: '+15005550101')

      prom_messages.shift
      expect(read.buyer).to have_attributes(key: '11', name: nil, phone: nil)
    end

    it 'prints nothing of what somebody wrote' do
      expect("#{entry.inspect} #{entry} #{read.inspect}").not_to match(/Text 7|Pat Example|\+15005550101/)
    end
  end

  describe '#open_file' do
    let(:url) { 'https://images.example/lamp.png' }
    let(:file) { Inclamo::Marketplaces::Values::RemoteFile.new(name: 'lamp.png', content_type: 'image/png', size: 4, ref: url) }

    before { allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34']) }

    def open_file(one = file)
      adapter.open_file(one, &:read)
    end

    it 'gives the file to the block, and Prom\'s key to nobody' do
      stub_request(:get, url).to_return(status: 200, body: 'lamp', headers: { 'Content-Type' => 'image/png' })

      expect(open_file).to eq('lamp')
      expect(a_request(:get, url).with { |request| request.headers.keys.none?('Authorization') }).to have_been_made.once
    end

    it 'says whether it may come another time' do
      { 404 => errors::NotFound, 403 => errors::NotFound, 500 => errors::Unavailable, 429 => errors::Unavailable }.each do |status, error|
        stub_request(:get, url).to_return(status: status)

        expect { open_file }.to raise_error(an_instance_of(error)) { |raised|
          expect("#{raised.message}#{raised.cause}").not_to include('images.example')
        }
      end
      stub_request(:get, url).to_timeout
      expect { open_file }.to raise_error(errors::Unavailable)
    end

    it 'takes no page of an error for the file' do
      stub_request(:get, url).to_return(status: 200, body: '<html></html>', headers: { 'Content-Type' => 'text/html' })

      expect { open_file }.to raise_error(errors::InvalidResponse)
    end

    it 'follows no address into our own network, and none that is no address' do
      ['http://127.0.0.1/lamp.png', 'http://169.254.169.254/latest', 'https://images.example/lamp.png', 'file:///etc/passwd',
       'lamp.png'].each do |ref|
        allow(Resolv).to receive(:getaddresses).and_return([ref[/\d+(\.\d+){3}/] || '10.0.0.5'])

        expect { open_file(file.with(ref: ref)) }.to raise_error(errors::Refused, /address/) { |raised| expect(raised.reason).to eq(:file_address) },
                                                     ref
      end
      expect { open_file(file.with(ref: nil)) }.to raise_error(errors::NotFound)
    end

    it 'takes no more than the installation does' do
      stub_request(:get, url).to_return(status: 200, body: 'x' * 2.megabytes, headers: { 'Content-Type' => 'image/png' })
      allow(GlobalConfigService).to receive(:load).and_call_original
      allow(GlobalConfigService).to receive(:load).with('MAXIMUM_FILE_UPLOAD_SIZE', anything).and_return(1)

      expect { open_file }.to raise_error(errors::Refused) { |raised| expect(raised.reason).to eq(:file_too_large) }
    end
  end
end
