# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/rozetka_chats')

# What is made of a message of a chat on Rozetka, and of its files. Every
# number, name and key is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Rozetka do
  include_context 'with a shop on Rozetka'

  before { stub_rozetka_search }

  # The messages of a chat that has these.
  def read(*messages, **)
    rozetka_chats.replace([rozetka_chat(1, messages, **)])
    rozetka.read(rozetka_thread(1), since: connection.started_at).messages
  end

  # Every text and number inside a value, whatever the value shows of itself.
  def everything_in(value)
    case value
    when Data then everything_in(value.to_h.values)
    when Hash then everything_in(value.to_a)
    when Array then value.flat_map { |one| everything_in(one) }
    else [value.to_s]
    end
  end

  it 'tells who wrote it, and makes no buyer of somebody unknown' do
    messages = [0, 1, 2, 3, '3', 4, nil].map.with_index(5) { |sender, id| rozetka_message(id, 'Hello', now, sender: sender) }

    expect(read(*messages).map { |one| [one.author, one.label.present?, one.text] })
      .to eq([[:platform, false, 'Hello'], [:platform, false, 'Hello'], [:shop, false, 'Hello'], [:buyer, false, 'Hello'], [:buyer, false, 'Hello'],
              [:system, true, 'Hello'], [:system, true, 'Hello']])
  end

  it 'gives the oldest first, and of one second the smaller number' do
    messages = [rozetka_message(10, 'Third', now), rozetka_message(9, 'Second', now), rozetka_message(11, 'First', now - 60)]

    expect(read(*messages).map(&:text)).to eq(%w[First Second Third])
  end

  it 'takes a time with a fraction, and in the zone of Kyiv in winter and in summer' do
    connection.started_at = Time.utc(2026, 1, 1)
    messages = [rozetka_message(5, 'Summer', '2026-07-01 12:00:00'), rozetka_message(6, 'Winter', '2026-12-28 11:59:51.298054')]

    expect(read(*messages).map(&:written_at)).to eq([Time.utc(2026, 7, 1, 9), Time.utc(2026, 12, 28, 9, 59, 51.298054r)])
  end

  it 'has what the shop wrote with its verdict, and none for the buyer' do
    messages = (0..5).map { |status| rozetka_message(10 + status, 'Hello', now, sender: 2, status: status) }
    messages << rozetka_message(16, 'Hello', now, sender: 2, status: nil) << rozetka_message(17, 'Hello', now, status: 2)

    expect(read(*messages).map { |one| [one.delivery, one.reason] })
      .to eq([[:waiting, nil], [:waiting, nil], [:blocked, :blocked_by_moderator], [:passed, nil], [:blocked, :blocked_automatically], [:passed, nil],
              [:waiting, nil], [nil, nil]])
  end

  it 'takes nothing of the manager, the order or the shop along' do
    chat = rozetka_chat(1, [rozetka_message(5, 'Good day', now, sender: 2)], **RozetkaChats::EXTRAS)
    stub_rozetka(rozetka_success({ chats: [chat] }))
    feed = described_class.feeds(connection).first
    held = everything_in([rozetka.list(feed, cursor: nil), rozetka.read(rozetka_thread(1), since: started_at)])

    expect(held.grep(/Good day/).size).to eq(2)
    RozetkaChats::NOT_READ.each { |words| expect(held.grep(/#{Regexp.escape(words)}/)).to be_empty }
  end

  it 'says neither text nor name when it is printed' do
    chat = described_class::Chat.new(rozetka_chat(1, [rozetka_message(5, 'Good day', now)]).deep_stringify_keys)
    entry = described_class::Entry.new(rozetka_message(5, 'Good day', now).stringify_keys, '1', now)

    expect([chat.inspect, entry.inspect]).to eq(["#<#{described_class}::Chat id=\"1\">", "#<#{described_class}::Entry id=\"5\">"])
  end

  it 'keeps a text that is broken or came as a number' do
    chat = rozetka_chat(1, [rozetka_message(5, 'BROKEN', now), rozetka_message(6, 4500, now)], user: { contact_fio: 'BROKEN' })
    answer = rozetka_success({ chats: [chat] })
    # The second half of an emoji whose first was cut off.
    stub_rozetka(answer.merge(body: answer[:body].gsub('BROKEN', 'Hi \\ude00')))
    reading = rozetka.read(rozetka_thread(1), since: started_at)

    expect(reading.messages.map(&:text)).to match([a_string_starting_with('Hi ').and(be_valid_encoding), '4500'])
    expect(reading.buyer.name).to start_with('Hi').and(be_valid_encoding)
  end

  # Zero is no number of anything: it stands where there is none.
  it 'makes no one of all that has the number 0' do
    messages = [rozetka_message(0, 'Hello', now - 1), rozetka_message(0, 'Are you there?', now)]
    rozetka_chats.replace([rozetka_chat(1, messages, user_id: 0, order_id: 0)])
    summary = rozetka.list(described_class.feeds(connection).first, cursor: nil).threads.sole

    expect(summary.messages.map(&:external_id)).to all(start_with('?')).and(satisfy { |ids| ids.uniq.size == 2 })
    expect(summary).to have_attributes(buyer: have_attributes(key: '700'), subject: nil)
    rozetka_chats.replace([rozetka_chat(1, messages, user_id: 0, user: nil)])
    expect(rozetka.read(rozetka_thread(1), since: started_at).buyer).to be_nil
  end

  it 'loses no message to another with the same number, and shows none twice' do
    first = rozetka_message(5, 'Hello', now - 1)
    second = rozetka_message(5, 'Are you there?', now)

    expect(read(first).map(&:external_id)).to eq(%w[5])
    [[first, second], [second, first]].each do |both|
      expect(read(*both).map { |one| [one.text, one.external_id] }).to match([['Hello', '5'], ['Are you there?', start_with('?')]])
    end
    expect(read(first, first).map(&:external_id)).to eq(%w[5])
  end

  # No example of Rozetka's shows the number its field tables name.
  describe 'a message without a number' do
    def unnumbered(body, at = now, **)
      rozetka_message(nil, body, at, **).except(:id)
    end

    it 'has a name that stays the same, whatever becomes of the message' do
      first = read(unnumbered('Good day', sender: 2, status: 0)).sole.external_id
      later = read(unnumbered('Good day', sender: 2, status: 3, read: kyiv(now)), unnumbered('Hello', now + 1)).first.external_id

      expect(first).to match(/\A\?\h{32}\z/)
      expect(later).to eq(first)
    end

    it 'is told apart from every other one' do
      file = rozetka_file(3, 'lamp.png')
      messages = [unnumbered('Hello'), unnumbered('Hello!'), unnumbered('Hello', now - 1), unnumbered('Hello', sender: 2),
                  unnumbered('Hello', files: [file]), unnumbered('Hello', files: [file.merge(id: 4)])]
      # Each read alone: together, two with one name would be told apart by their count.
      names = messages.map { |one| read(one).sole.external_id }
      rozetka_chats.replace([rozetka_chat(2, [unnumbered('Hello')])])

      expect(names.uniq.size).to eq(6)
      expect(names).not_to include(rozetka.read(rozetka_thread(2), since: started_at).messages.sole.external_id)
    end

    it 'is counted where two of one second are the same' do
      one = read(unnumbered('Hello')).sole.external_id
      two = read(unnumbered('Hello'), unnumbered('Hello')).map(&:external_id)

      expect(two.uniq.size).to eq(2)
      expect(two.first).to eq(one)
    end

    it 'changes the marker of its chat' do
      feed = described_class.feeds(connection).first
      markers = [[unnumbered('Hello')], [unnumbered('Hello')], [unnumbered('Hello'), unnumbered('Hello')]].map do |messages|
        rozetka_chats.replace([rozetka_chat(1, messages)])
        rozetka.list(feed, cursor: nil).threads.sole.marker
      end

      expect(markers[1]).to eq(markers[0])
      expect(markers[2]).not_to eq(markers[0])
    end
  end

  it 'keeps a message whose time cannot be read, at the time of its chat' do
    ['yesterday', nil, '2026-02-31 10:00:00', 1_798_452_000].each do |at|
      messages = [rozetka_message(5, 'Good day', now - 60).merge(created: at)]

      expect(read(*messages, updated: kyiv(now)).map { |one| [one.text, one.written_at] }).to eq([['Good day', now]]), "for #{at.inspect}"
    end
    expect { read(rozetka_message(5, 'Good day', now).merge(created: nil), updated: nil) }.to raise_error(errors::InvalidResponse)
  end

  it 'has a line in place of a message with nothing in it, which stays the buyer\'s' do
    expect(read(rozetka_message(5, "\u0000", now), rozetka_message(6, nil, now)).map { |one| [one.author, one.text, one.label] })
      .to eq([[:buyer, nil, 'inclamo.marketplaces.messages.unknown']] * 2)
  end

  describe 'files' do
    let(:url) { "#{RozetkaChats::ROZETKA_API}/messages/download-file/3" }
    let(:file) { read(rozetka_message(5, '', now, files: [rozetka_file(3, 'lamp.png')])).sole.files.sole }

    before { allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34']) }

    def open_file(one = file)
      rozetka.open_file(one, &:read)
    end

    it 'come with a message, by their names' do
      files = [rozetka_file(3, 'lamp.png'), rozetka_file(4, 'bill.pdf', typeName: 'PDF'), rozetka_file(5, 'list.xlsx', typeName: 'EXCEL'),
               rozetka_file(6, nil, size: 'large')]
      message = read(rozetka_message(5, '', now, files: files)).sole

      expect(message).to have_attributes(text: nil, label: nil)
      expect(message.files.map { |one| [one.name, one.content_type, one.size, one.ref] })
        .to eq([['lamp.png', 'image/png', 4, '3'], ['bill.pdf', 'application/pdf', 4, '4'],
                ['list.xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 4, '5'], ['file', nil, nil, '6']])
    end

    it 'are asked for with the key' do
      stub_request(:get, url).to_return(status: 200, body: 'lamp', headers: { 'Content-Type' => 'image/png' })

      expect(open_file).to eq('lamp')
      expect(a_request(:get, url).with(headers: { 'Authorization' => "Bearer #{RozetkaChats::ROZETKA_KEY}" })).to have_been_made.once
    end

    it 'are not taken from a failure, which comes under the status 200' do
      { 0 => errors::Unavailable, 1005 => errors::Refused, 1010 => errors::Forbidden, 1019 => errors::NotFound, 1020 => errors::Unauthorized }
        .each do |code, error|
          stub_request(:get, url).to_return(rozetka_failure(code))
          given = false

          expect { rozetka.open_file(file) { given = true } }.to raise_error(an_instance_of(error)), code.to_s
          expect(given).to be(false)
        end
    end

    it 'are not taken from a failure with a line before it' do
      stub_request(:get, url).to_return(status: 200, body: "\n#{rozetka_failure(1019)[:body]}")

      expect { open_file }.to raise_error(errors::NotFound)
    end

    it 'may begin as a failure does, and be none' do
      ['{\rtf1\ansi Lamp}', '{', '{"success":true}', '{"lamp":1}'].each do |body|
        stub_request(:get, url).to_return(status: 200, body: body, headers: { 'Content-Type' => 'application/octet-stream' })

        expect(open_file).to eq(body)
      end
    end

    it 'cannot be opened without a number' do
      expect { open_file(file.with(ref: nil)) }.to raise_error(errors::NotFound)
      expect(a_request(:get, /download-file/)).not_to have_been_made
    end
  end
end
