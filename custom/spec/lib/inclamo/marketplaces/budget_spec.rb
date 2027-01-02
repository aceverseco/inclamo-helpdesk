# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

RSpec.describe Inclamo::Marketplaces::Budget do
  include_context 'with the test marketplace'

  let(:errors) { Inclamo::Marketplaces::Error }
  let(:shop) { create(:inclamo_marketplace_connection, platform: 'test') }
  let(:other_shop) { create(:inclamo_marketplace_connection, platform: 'test') }

  before { travel_to(Time.utc(2026, 12, 28, 10, 0, 20)) }

  def spend(purpose = :poll, connection: shop, platform: test_market)
    described_class.new(platform, connection, purpose).spend!
    :asked
  rescue errors::Throttled => e
    [e.class, e.retry_after]
  end

  def heed(error, connection: shop)
    described_class.new(test_market, connection, :poll).heed(error)
  end

  def throttled(seconds)
    errors::Throttled.new('test answered 429', retry_after: seconds)
  end

  def blocked(seconds)
    errors::EgressBlocked.new('test shut us out', retry_after: seconds)
  end

  describe "the minute's calls" do
    it 'lets reading use four fifths of them, all shops together, and keeps the rest for replies and checks' do
      expect(Array.new(48) { |n| spend(connection: n.even? ? shop : other_shop) }).to all(eq(:asked))
      expect(spend).to eq([errors::OverBudget, 40])
      expect(spend(connection: other_shop)).to eq([errors::OverBudget, 40])

      expect(Array.new(6) { [spend(:reply), spend(:check)] }.flatten).to all(eq(:asked))
      expect(spend(:reply)).to eq([errors::OverBudget, 40])
    end

    it 'leaves reading less where replies took more than their part' do
      Array.new(50) { spend(:reply) }

      expect(spend).to eq([errors::OverBudget, 40])
      expect(spend(:reply)).to eq(:asked)
    end

    it 'stops public pages at half of what reading may use, and leaves the rest to the chats' do
      expect(Array.new(24) { spend(:public) }).to all(eq(:asked))
      expect(spend(:public, connection: other_shop)).to eq([errors::OverBudget, 40])

      expect(Array.new(24) { spend }).to all(eq(:asked))
      expect(spend).to eq([errors::OverBudget, 40])
    end

    it 'begins anew with the next minute' do
      Array.new(60) { spend(:reply) }
      travel_to(Time.utc(2026, 12, 28, 10, 1, 0))

      expect(spend).to eq(:asked)
    end

    it 'does not count a call it held back' do
      Array.new(49) { spend }

      expect(Array.new(12) { spend(:reply) }).to all(eq(:asked))
    end

    # The methods of such a platform have limits of their own (MethodBudget).
    it 'is not counted where the platform names no number for an address, and what the platform asked for still holds' do
      allow(test_market).to receive(:requests_per_minute).and_return(nil)

      expect(Array.new(200) { spend }).to all(eq(:asked))
      heed(throttled(600))
      expect([spend, spend(:reply)]).to eq([[errors::Throttled, 600], :asked])
      heed(blocked(1200))
      expect([spend, spend(:reply)]).to all(eq([errors::EgressBlocked, 1200]))
    end

    it 'is counted for each address and each platform' do
      Array.new(48) { spend }

      with_modified_env(INCLAMO_MARKETPLACE_EGRESS: 'second-address') { expect(spend).to eq(:asked) }
      expect(spend(platform: Inclamo::Marketplaces::Adapters::Prom)).to eq(:asked)
      with_modified_env(INCLAMO_MARKETPLACE_EGRESS: ' ') { expect(spend.first).to eq(errors::OverBudget) }
    end
  end

  describe 'a shop that is asked to slow down' do
    it 'is not read before the time the platform named; its replies and the other shops go on' do
      heed(throttled(3600))

      expect([spend, spend(:public)]).to all(eq([errors::Throttled, 3600]))
      expect(spend(:reply)).to eq(:asked)
      expect(spend(connection: other_shop)).to eq(:asked)
      travel_to(59.minutes.from_now)
      expect(spend).to eq([errors::Throttled, 60])
      travel_to(1.minute.from_now)
      expect(spend).to eq(:asked)
    end

    it 'keeps the later of two times' do
      heed(throttled(600))
      heed(throttled(60))
      expect(spend).to eq([errors::Throttled, 600])
      heed(throttled(900))
      expect(spend).to eq([errors::Throttled, 900])
    end

    it 'waits for no time where none was named, nor for one of our own' do
      heed(throttled(nil))
      heed(errors::OverBudget.new('used up', retry_after: 40))
      heed(errors::Unavailable.new('test answered 500'))

      expect(spend).to eq(:asked)
    end

    it 'may be one that is being connected and has no row' do
      fresh = build(:inclamo_marketplace_connection, platform: 'test')
      heed(throttled(60), connection: fresh)

      expect(spend(:check, connection: fresh)).to eq(:asked)
    end
  end

  describe 'an address the platform shut out' do
    it 'asks nothing for any shop until the time named, replies included' do
      heed(blocked(1200))

      expect(spend).to eq([errors::EgressBlocked, 1200])
      expect(spend(:reply, connection: other_shop)).to eq([errors::EgressBlocked, 1200])
      expect(spend(:check, connection: build(:inclamo_marketplace_connection))).to eq([errors::EgressBlocked, 1200])
      with_modified_env(INCLAMO_MARKETPLACE_EGRESS: 'second-address') { expect(spend).to eq(:asked) }
      expect(spend(platform: Inclamo::Marketplaces::Adapters::Prom)).to eq(:asked)
    end

    it 'waits half an hour where no time was named' do
      heed(blocked(nil))

      expect(spend).to eq([errors::EgressBlocked, 1800])
    end

    # 10:00:20 and 1200 seconds: at 10:20 on a clock it is not over yet.
    it 'is known to whoever asks for the platform, behind any address, by the minute it is over' do
      expect(described_class.shut_out_until('test')).to be_nil

      with_modified_env(INCLAMO_MARKETPLACE_EGRESS: 'second-address') { heed(blocked(1200)) }
      heed(throttled(3600))
      heed(blocked(600))

      expect(described_class.shut_out_until('test')).to eq(Time.utc(2026, 12, 28, 10, 21))
      expect(described_class.shut_out_until('prom')).to be_nil
      travel_to(Time.utc(2026, 12, 28, 10, 20, 20))
      expect(described_class.shut_out_until('test')).to be_nil
    end
  end

  it 'shortens in the tests what we chose, never what the platform named' do
    with_modified_env(INCLAMO_E2E: '1', INCLAMO_MARKETPLACE_WAIT_SECONDS: '3') do
      heed(blocked(nil))
      expect(spend).to eq([errors::EgressBlocked, 3])
      heed(blocked(1200))
      expect(spend).to eq([errors::EgressBlocked, 1200])
      heed(throttled(600))
      travel_to(20.minutes.from_now - 11.minutes)
      expect(spend).to eq([errors::EgressBlocked, 660])
    end
  end
end
