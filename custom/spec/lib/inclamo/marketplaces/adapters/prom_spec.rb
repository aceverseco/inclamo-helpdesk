# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')

# Prom's answers in the form of its documentation. Every number, name and key
# is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Prom do
  let(:connection) { build(:inclamo_marketplace_connection, platform: 'prom', credentials: { 'token' => 'prom-key-for-specs' }) }
  let(:rooms_url) { 'https://my.prom.ua/api/v1/chat/rooms' }
  let(:errors) { Inclamo::Marketplaces::Error }

  def rooms(*names)
    { status: 'ok', data: { rooms: names.map.with_index(1) { |name, n| room(name, n) } } }
  end

  def room(name, number)
    { id: number, ident: name, date_sent: '2026-12-28T10:00:00', status: 'active', last_message_id: 1000 + number, buyer_client_id: nil }
  end

  def stub_rooms(answer = rooms, status: 200, headers: {})
    stub_request(:get, rooms_url).with(query: hash_including({}))
                                 .to_return(status: status, body: answer.is_a?(String) ? answer : answer.to_json, headers: headers)
  end

  def platform_answers(how)
    case how
    when :dialogs then stub_rooms(rooms('11_500_buyer', '12_500_buyer'))
    when :wrong_key then stub_rooms({ error: 'Not Authenticated' }, status: 401)
    when :no_right then stub_rooms({ error: 'Forbidden' }, status: 403)
    when :throttled then stub_rooms('', status: 429, headers: { 'Retry-After' => '30' })
    when :broken then stub_rooms('<html>Internal Server Error</html>', status: 500)
    when :silent then stub_request(:get, rooms_url).with(query: hash_including({})).to_timeout
    when :nonsense then stub_rooms('<html>Sign in</html>')
    end
  end

  def check
    Inclamo::Marketplaces.adapter(connection, purpose: :check).check
  end

  it_behaves_like 'a marketplace adapter'

  it 'calls Prom, or a stand-in in the end-to-end environment only' do
    with_modified_env(INCLAMO_MARKETPLACE_PROM_URL: 'http://stand-in.test/prom', INCLAMO_E2E: nil) do
      expect(described_class.base_url).to eq('https://my.prom.ua/api/v1')
    end
    with_modified_env(INCLAMO_MARKETPLACE_PROM_URL: 'http://stand-in.test/prom', INCLAMO_E2E: '1') do
      expect(described_class.base_url).to eq('http://stand-in.test/prom')
    end
  end

  describe '#check' do
    it 'reads the newest dialogs of the site with the key' do
      stub_rooms

      check

      expect(a_request(:get, rooms_url).with(query: { project: 'promua', sort: 'desc', limit: '20' },
                                             headers: { 'Authorization' => 'Bearer prom-key-for-specs' })).to have_been_made.once
    end

    it "takes the shop's number from its dialogs, and nothing else" do
      stub_rooms(rooms('11_500_buyer', '12_500_buyer'))

      expect(check).to have_attributes(external_account_id: '500', name: nil, expires_at: nil)
    end

    it 'takes the key of a shop nobody has written to, without a number' do
      stub_rooms

      expect(check.external_account_id).to be_nil
    end

    it 'passes over a dialog without a name' do
      stub_rooms({ status: 'ok', data: { rooms: [{ id: 1 }, 'text', nil, room('11_500_buyer', 2), room('12_500_buyer', 3)] } })

      expect(check.external_account_id).to eq('500')
    end

    it 'tells those dialogs with their time, which is in UTC, and nothing of who wrote' do
      nameless = room(nil, 3)
      timeless = room('13_500_buyer', 4).merge(date_sent: 'yesterday')
      stub_rooms({ status: 'ok', data: { rooms: [room('11_500_buyer', 1), nameless, room('x' * 256, 2), timeless] } })

      expect(check.dialogs.map { |one| [one.site, one.kind, one.external_id, one.marker, one.last_message_at, one.buyer] })
        .to eq([['prom', 'chat', '11_500_buyer', nil, Time.utc(2026, 12, 28, 10), nil], ['prom', 'chat', '13_500_buyer', nil, nil, nil]])
    end

    it 'names the right that is missing' do
      platform_answers(:no_right)

      expect { check }.to raise_error(errors::Forbidden) { |error| expect(error).to have_attributes(right: :chat, http_status: 403) }
    end

    it 'keeps the time Prom asks to wait' do
      platform_answers(:throttled)

      expect { check }.to raise_error(errors::Throttled) { |error| expect(error.retry_after).to eq(30) }
    end

    it "does not take a failure inside a 200 for an answer, and keeps Prom's words out of the message" do
      stub_rooms({ status: 'error', message: 'Chat is disabled' })

      expect { check }.to raise_error(errors::Refused) { |error|
        expect(error.reason).to eq('Chat is disabled')
        expect(error.message).not_to include('Chat is disabled')
        expect(error).not_to be_outcome_unknown
      }
    end

    it 'does not take JSON of another form for an answer' do
      [{ status: 'ok' }, { status: 'ok', data: [] }, { status: 'ok', data: { rooms: nil } }, [], '"ok"', 'null', ''].each do |answer|
        stub_rooms(answer)

        expect { check }.to raise_error(errors::InvalidResponse), "for #{answer.inspect}"
      end
    end

    it 'refuses a key no header can carry without asking Prom' do
      calls = stub_rooms
      ["prom-key\nX-Other: 1", 'ключ', 'prom key', ''].each do |token|
        connection.credentials = { 'token' => token }

        expect { check }.to raise_error(errors::Unauthorized), "for #{token.inspect}"
      end

      expect(calls).not_to have_been_requested
    end
  end

  describe 'its sites' do
    it 'are Prom and Bigl, each a list of its own, and not every shop has the second' do
      expect(described_class.feeds(connection).map { |feed| [feed.key, feed.seconds, feed.optional, feed.right] })
        .to eq([['prom', 30, false, :chat], ['bigl', 60, true, :chat]])
      expect(described_class.several_sites).to eq(%w[prom bigl])
    end

    it 'have names and channels of their own, and what names no site is Prom' do
      expect(['prom', 'bigl', nil, '', 'another'].map { |site| [described_class.title(site), described_class.channel(site)] })
        .to eq([['Prom.ua', 'prom'], %w[Bigl bigl], ['Prom.ua', 'prom'], ['Prom.ua', 'prom'], ['Prom.ua', 'prom']])
      expect(described_class.title).to eq('Prom.ua')
    end
  end

  describe '.foreign?' do
    it "is a dialog whose name holds another shop's number" do
      expect(described_class.foreign?('7_900_buyer', '500')).to be(true)
      expect(described_class.foreign?('7_500_buyer', '500')).to be(false)
    end

    it 'cannot be told while our number is not known, nor of a name of another form' do
      expect([described_class.foreign?('7_900_buyer', nil), described_class.foreign?('7_900_buyer', ''),
              described_class.foreign?('7_900_seller', '500'), described_class.foreign?("7_900_buyer\n", '500'),
              described_class.foreign?(nil, '500')]).to all(be_nil)
    end
  end

  describe '.own_account' do
    def number(*names)
      described_class.own_account(names)
    end

    it 'is certain once two users have dialogs under one number' do
      expect(number('11_500_buyer', '12_500_buyer')).to eq('500')
    end

    it 'is not certain without dialogs, or with those of one user' do
      expect(number).to be_nil
      expect(number('11_500_buyer')).to be_nil
      expect(number('11_500_buyer', '11_500_buyer')).to be_nil
    end

    it 'is not led by a chat with another shop, also when it comes first' do
      expect(number('7_900_buyer', '11_500_buyer')).to be_nil
      expect(number('7_900_buyer', '11_500_buyer', '12_500_buyer')).to eq('500')
    end

    it 'is not certain while two numbers have as many users' do
      expect(number('7_900_buyer', '8_900_buyer', '11_500_buyer', '12_500_buyer')).to be_nil
      expect(number('7_900_buyer', '8_900_buyer', '11_500_buyer', '12_500_buyer', '13_500_buyer')).to eq('500')
    end

    it 'keeps the one that was certain until another has two users more, and is certain of neither meanwhile' do
      ours = %w[11_500_buyer 12_500_buyer]
      theirs = %w[6_900_buyer 7_900_buyer 8_900_buyer 9_900_buyer]

      expect((1..4).map { |n| described_class.own_account(ours + theirs.first(n), '500') }).to eq(['500', nil, nil, '900'])
    end

    it 'takes the one that was certain for one with two users, also where not all of its dialogs are there' do
      theirs = %w[6_900_buyer 7_900_buyer 8_900_buyer 9_900_buyer]

      expect((0..4).map { |n| described_class.own_account(theirs.first(n), '500') }).to eq(['500', '500', nil, nil, '900'])
    end

    it 'does not count names of another form' do
      expect(number('11_500_seller', '12_500', "11_500_buyer\n", 'x_500_buyer', nil, 500)).to be_nil
      expect(number('11_500_seller', '12_500_buyer', '13_500_buyer')).to eq('500')
    end
  end
end
