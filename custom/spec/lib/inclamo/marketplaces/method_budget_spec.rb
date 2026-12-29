# frozen_string_literal: true

require 'rails_helper'

# The count of a platform that limits each of its methods on its own.
RSpec.describe Inclamo::Marketplaces::MethodBudget do
  let(:connection) { build_stubbed(:inclamo_marketplace_connection) }

  before { freeze_time }

  # Whether the call may be made, of a method the platform takes ten times a
  # minute: eight of them are ours, and six of a reading.
  def spend(purpose = :reply, method: :list, of: connection)
    described_class.new(of, purpose).spend!(method, 10)
    true
  rescue Inclamo::Marketplaces::Error::OverBudget
    false
  end

  def spent(count, ...)
    Array.new(count) { spend(...) }.count(true)
  end

  it 'gives four fifths of the documented number, and a reading a fifth less' do
    expect(spent(9, :poll)).to eq(6)
    expect(spent(9, :reply)).to eq(2)
    expect(spent(1, :check)).to eq(0)
  end

  it 'counts each method and each shop on its own' do
    expect(spent(9)).to eq(8)
    expect([spent(9, method: :send), spent(9, of: build_stubbed(:inclamo_marketplace_connection))]).to eq([8, 8])
  end

  it 'gives a call back sixty seconds after it was made, and says how long that is' do
    spent(4)
    travel(45.seconds)
    spent(4)

    travel(14.seconds)
    expect { described_class.new(connection, :reply).spend!(:list, 10) }
      .to raise_error(an_instance_of(Inclamo::Marketplaces::Error::MethodOverBudget).and(have_attributes(retry_after: 1, outcome_unknown?: false)))

    travel(1.second)
    expect(spent(9)).to eq(4)
  end

  it 'does not count a call that was held back' do
    spent(8)
    travel(59.seconds)
    expect(spent(20)).to eq(0)

    travel(2.seconds)
    expect(spent(9)).to eq(8)
  end

  it 'holds nobody back who has no row yet, and leaves nothing behind for one' do
    expect(spent(20, :check, of: build(:inclamo_marketplace_connection))).to eq(20)
    spend
    left = Redis::Alfred.with { |redis| redis.ttl("inclamo:marketplace:method:#{connection.id}:list") }

    expect(left).to be_between(60, 120)
  end
end
