# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_conversations')

# Two keys of one shop on a platform that names no shop, but numbers its dialogs
# for all shops together. Where the names of the dialogs tell the shop's number:
# filing_failures_spec.rb.
RSpec.describe Inclamo::Marketplaces::ShopNumber do
  include ActiveJob::TestHelper

  include_context 'with dialogs filed'

  # Connected an hour ago, by another account.
  let(:second) { another_connection }
  let(:going_on) { ['connected', nil] }
  let(:stopped) { %w[refused connected_elsewhere] }

  before { test_market.unique_dialogs = true }

  def another_connection(since = 1.hour.ago)
    create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'test', started_at: since, connected_at: since)
  end

  def state_of(connection)
    connection.reload.values_at(:status, :problem)
  end

  def filed_in(connection)
    Message.where(inbox_id: connection.inbox_id).pluck(:content)
  end

  it 'stops the one connected later before anything is read or filed for it' do
    market.write('c1', 'Is it in stock?')
    poll
    test_market.calls.clear

    poll(second)

    expect(state_of(second)).to eq(stopped)
    expect(filed_in(second)).to be_empty
    expect(calls(:read)).to be_empty
    expect(state_of(shop)).to eq(going_on)
    expect(filed_in(shop)).to eq(['Is it in stock?'])
  end

  it 'stops the later one also when it was the first to see the dialog, and the earlier one files it' do
    market.write('c1', 'Is it in stock?')
    poll(second)
    expect(state_of(second)).to eq(going_on)

    poll

    expect(state_of(second)).to eq(stopped)
    expect(state_of(shop)).to eq(going_on)
    expect(filed_in(shop)).to eq(['Is it in stock?'])
  end

  it 'knows it by a dialog in which nobody has written since' do
    market.write('c1', at: 2.hours.ago)
    poll

    poll(second)

    expect(state_of(second)).to eq(stopped)
  end

  it 'knows it by a dialog that was seen earlier and waits' do
    market.write('c1')
    market.failures[[:read, 'c1']] = Inclamo::Marketplaces::Error::Unavailable.new('test answered 500')
    poll(second)
    market.failures.clear
    # The worker of the first shop stops before it has compared anything.
    allow(described_class).to receive(:settle!).and_raise(NoMemoryError)
    expect { poll }.to raise_error(NoMemoryError)
    allow(described_class).to receive(:settle!).and_call_original
    test_market.calls.clear

    travel(2.minutes)
    poll(second)

    # The list has shown it before, and does not again.
    expect(calls(:list)).not_to be_empty
    expect(state_of(second)).to eq(stopped)
    expect(filed_in(second)).to be_empty
  end

  it 'knows it by a dialog that is shown again, though nothing in it is new' do
    market.write('c1', at: 2.hours.ago)
    poll(second)
    allow(described_class).to receive(:settle!).and_raise(NoMemoryError)
    expect { poll }.to raise_error(NoMemoryError)
    allow(described_class).to receive(:settle!).and_call_original
    second.feeds.update_all(cursor: nil)

    travel(1.minute)
    poll(second)

    expect(state_of(second)).to eq(stopped)
  end

  it 'stops the one whose key was entered later, though it was connected first' do
    market.write('c1', 'Is it in stock?')
    poll(second)
    shop.update!(key_entered_at: 1.minute.ago)

    poll

    expect(state_of(shop)).to eq(stopped)
    expect(filed_in(shop)).to be_empty
    expect(state_of(second)).to eq(going_on)
  end

  it 'does not count what was shown to an earlier key' do
    market.write('c1', 'Is it in stock?')
    poll
    shop.update!(key_entered_at: 1.minute.from_now)

    poll(second)

    expect([shop, second].map { |one| state_of(one) }).to all(eq(going_on))
    expect(filed_in(second)).to eq(['Is it in stock?'])
  end

  it 'counts a shop whose key is refused: it is taken all the same' do
    market.write('c1')
    poll
    shop.refuse!

    poll(second)

    expect(state_of(second)).to eq(stopped)
  end

  it 'does not count one that was disconnected, or that was stopped for it before' do
    market.write('c1', 'Is it in stock?')
    poll
    poll(second)
    shop.disconnect!
    third = another_connection(1.minute.ago)

    poll(third)

    expect(state_of(third)).to eq(going_on)
    expect(filed_in(third)).to eq(['Is it in stock?'])
    expect(state_of(second)).to eq(stopped)
  end

  # That the numbers are one on the platform may be a guess of the adapter's.
  it 'leaves a shop alone whose dialog of the same number is with somebody else' do
    market.write('c1', 'Is it in stock?')
    poll
    market.set_buyer('c1', Inclamo::Marketplaces::Values::Buyer.new(key: 'somebody-else', name: 'Kim Example', phone: nil, attributes: {}))

    poll(second)

    expect([shop, second].map { |one| state_of(one) }).to all(eq(going_on))
    expect(filed_in(second)).to eq(['Is it in stock?'])
  end

  it 'says nothing of a shop where a platform does not number its dialogs for all' do
    test_market.unique_dialogs = false
    market.write('c1')

    poll
    poll(second)

    expect([shop, second].map { |one| state_of(one) }).to all(eq(going_on))
  end
end
