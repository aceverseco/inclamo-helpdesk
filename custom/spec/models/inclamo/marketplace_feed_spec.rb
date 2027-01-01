# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::MarketplaceFeed do
  let(:feed) { create(:inclamo_marketplace_feed) }

  it 'starts with nothing read' do
    expect(feed.reload).to have_attributes(cursor: nil, baseline_at: nil, next_poll_at: nil, polled_at: nil, failures: 0, problem: nil)
  end

  it 'is one of its name for a shop' do
    second = build(:inclamo_marketplace_feed, connection: feed.connection, key: feed.key)

    expect(second).not_to be_valid
    expect { second.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'may have the same name for another shop' do
    expect(create(:inclamo_marketplace_feed, key: feed.key)).to be_persisted
  end

  it 'says how it is read: not yet, well, or with what trouble' do
    states = [{}, { problem: 'not_given' }, { cursor: '7', problem: nil }, { problem: 'no_answer' }].map do |change|
      feed.update!(change)
      feed.state
    end

    expect(states).to eq(%w[not_read not_given working no_answer])
  end

  it 'was never given where not a page of it came, and no dialog of its site is known from before' do
    connection = feed.connection
    feed.update!(key: 'bigl')
    create(:inclamo_marketplace_thread, connection: connection, site: 'prom')
    expect(feed).to be_never_given

    create(:inclamo_marketplace_thread, connection: connection, site: 'bigl')
    expect(feed).to have_attributes(never_given?: false, never_read?: true)
  end

  it 'is in trouble with every problem but that of a list the shop does not have' do
    given = create(:inclamo_marketplace_feed, problem: 'no_answer')
    create(:inclamo_marketplace_feed, problem: 'not_given')
    feed

    ours = create(:inclamo_marketplace_feed, problem: 'other')

    expect(described_class.in_trouble).to contain_exactly(given, ours)
    expect(described_class.unanswered.pluck(:problem)).to contain_exactly('no_answer', 'not_given')
  end
end
