# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/rozetka_chats')

# Two shops on Rozetka connected here, and their keys mixed up. Rozetka does not
# say whose a key is: the chats do. Every key, number and name is made up.
RSpec.describe Inclamo::Marketplaces::ShopNumber do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers
  include RozetkaChats

  include_context 'with no marketplace calls counted'

  let(:chats_of) { { x: [], y: [] } }
  # Which shop each key opens.
  let(:keys) { { 'key-x' => :x, 'second-key-x' => :x, 'third-key-x' => :x, 'key-y' => :y, 'second-key-y' => :y } }
  let(:message_numbers) { (5001..).each }
  let(:first) { connect('key-x') }
  let(:second) { connect('key-y') }
  let(:going_on) { ['connected', nil] }
  let(:stopped) { %w[refused connected_elsewhere] }

  around { |example| with_modified_env(INCLAMO_MARKETPLACES: 'rozetka') { example.run } }

  before do
    travel_to(Time.utc(2026, 12, 28, 10, 0, 0))
    stub_request(:get, RozetkaChats::ROZETKA_SEARCH).with(query: hash_including({})).to_return do |request|
      rozetka_chats.replace(chats_of.fetch(keys.fetch(request.headers['Authorization'].delete_prefix('Bearer '))))
      rozetka_success(rozetka_page(Rack::Utils.parse_query(request.uri.query)))
    end
  end

  def connect(key)
    travel(1.minute)
    Inclamo::Marketplaces::Connect.call(account: create(:account), platform: 'rozetka', name: 'Example Shop', credentials: { 'token' => key })
  end

  def enter(key, connection)
    travel(1.minute)
    Inclamo::Marketplaces::ReplaceCredentials.call(connection: connection.reload, credentials: { 'token' => key })
  end

  # A buyer, who has the number of his chat, writes to a shop.
  def write(shop, chat, text)
    travel(10.seconds)
    earlier = chats_of[shop].find { |one| one[:id] == chat }&.fetch(:messages).to_a
    chats_of[shop].delete_if { |one| one[:id] == chat }
    chats_of[shop] << rozetka_chat(chat, [*earlier, rozetka_message(message_numbers.next, text, Time.current)], buyer: 700 + chat)
  end

  # The next readings of these connections, in this order.
  def read(*connections, times: 1)
    times.times do
      travel(1.minute)
      connections.each { |one| Inclamo::Marketplaces::Poll.call(one.id, one.feeds.ids, Time.current) }
    end
  end

  def states
    [first, second].map { |one| one.reload.values_at(:status, :problem) }
  end

  def filed_in(connection)
    Message.incoming.where(inbox_id: connection.inbox_id).order(:created_at, :id).pluck(:content)
  end

  # Both read their own shop, in which somebody has written.
  def both_are_read
    [first, second]
    write(:x, 1, 'To X')
    write(:y, 2, 'To Y')
    read(first, second)
    expect([filed_in(first), filed_in(second)]).to eq([['To X'], ['To Y']])
  end

  describe 'the key of the first shop entered at the second' do
    before { both_are_read }

    it 'stops the second, which goes on with its own key and has all that was written meanwhile' do
      enter('second-key-x', second)
      # More than a page, over an hour, and then somebody writes to the other shop.
      meanwhile = Array.new(25) { |n| "Meanwhile #{n}" }
      meanwhile.each.with_index(10) do |text, chat|
        travel(2.minutes)
        write(:y, chat, text)
      end
      write(:x, 1, 'To X again')
      read(second)
      expect(states).to eq([going_on, stopped])
      expect(filed_in(second)).to eq(['To Y'])

      enter('key-y', second)
      read(second, first, times: 3)
      write(:y, 2, 'To Y again')
      write(:x, 1, 'To X once more')
      read(second, first, times: 2)

      expect(states).to eq([going_on, going_on])
      expect(filed_in(second)).to eq(['To Y', *meanwhile, 'To Y again'])
      expect(filed_in(first)).to eq(['To X', 'To X again', 'To X once more'])
    end

    it 'leaves none of its chats there, and nothing that waits for the wrong shop' do
      enter('second-key-x', second)
      write(:x, 3, 'A new chat')
      read(second)
      write(:x, 1, 'To X again')
      read(first)

      expect(second.threads.pluck(:external_id)).to eq(['2'])
      expect(second.threads.waiting).to be_empty
      expect(filed_in(first)).to eq(['To X', 'A new chat', 'To X again'])
    end

    it 'does the same where the second is disconnected and connected again with its own key' do
      enter('second-key-x', second)
      write(:x, 3, 'A new chat')
      read(second)

      second.disconnect!
      enter('key-y', second)
      write(:y, 2, 'To Y again')
      read(second, first, times: 2)

      expect(states).to eq([going_on, going_on])
      expect(filed_in(second)).to eq(['To Y', 'To Y again'])
    end
  end

  # It was connected first, and all the same it is the one with the wrong key.
  describe 'the key of the second shop entered at the first' do
    before { both_are_read }

    it 'stops the first and leaves the second alone, also after the first has its own key again' do
      enter('second-key-y', first)
      write(:y, 2, 'To Y meanwhile')
      read(first, second)
      expect(states).to eq([stopped, going_on])
      expect(filed_in(first)).to eq(['To X'])

      write(:x, 1, 'To X meanwhile')
      enter('key-x', first)
      read(first, second)
      write(:y, 2, 'To Y again')
      read(second, first, times: 2)

      expect(states).to eq([going_on, going_on])
      expect(filed_in(first)).to eq(['To X', 'To X meanwhile'])
      expect(filed_in(second)).to eq(['To Y', 'To Y meanwhile', 'To Y again'])
    end

    # The chat was in no other inbox yet, so it was filed there.
    it 'does not count what the first has filed with that key once it has its own' do
      write(:y, 4, 'A new chat of Y')
      chats_of[:y].delete_if { |one| one[:id] == 2 }
      enter('second-key-y', first)
      read(first)
      expect(filed_in(first)).to eq(['To X', 'A new chat of Y'])

      enter('key-x', first)
      write(:y, 4, 'And one more question')
      read(second, first, times: 2)

      expect(states).to eq([going_on, going_on])
      expect(filed_in(second)).to eq(['To Y', 'A new chat of Y', 'And one more question'])
      expect(filed_in(first)).to eq(['To X', 'A new chat of Y'])
    end
  end

  describe 'a second key of one shop' do
    # The second is connected with a key of the first one's shop, and stopped. Its
    # chat is one from before that, so nothing of it waits there.
    def both_are_of_one_shop
      keys['key-y'] = :x
      first
      write(:x, 1, 'To X')
      read(first)
      travel(1.hour)
      read(second)
      expect(states).to eq([going_on, stopped])
    end

    it 'is stopped again, before anything is filed, when it is replaced by a third' do
      both_are_of_one_shop

      enter('third-key-x', second)
      write(:x, 3, 'A new chat')
      read(second)

      expect(states).to eq([going_on, stopped])
      expect(filed_in(second)).to be_empty
      read(first)
      expect(filed_in(first)).to eq(['To X', 'A new chat'])
    end

    it 'is stopped as well when it is entered at a shop that has read another one until now' do
      both_are_read
      enter('second-key-x', second)
      read(second)
      enter('third-key-x', second)
      write(:x, 3, 'A new chat')

      read(second)

      expect(states).to eq([going_on, stopped])
      expect(filed_in(second)).to eq(['To Y'])
    end

    it 'takes the place of the first once that one is disconnected' do
      both_are_of_one_shop
      first.disconnect!

      enter('key-y', second)
      write(:x, 1, 'To X again')
      read(second)

      expect(second.reload).to be_connected
      expect(filed_in(second)).to eq(['To X', 'To X again'])
    end
  end
end
