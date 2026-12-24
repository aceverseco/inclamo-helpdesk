# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::Meta::Cursor do
  let(:positions) { { 'facebook:1/posts' => ['AFTER', [1_766_000_000, '1_2']], 'facebook:1/reels' => [nil, nil] } }

  def pack(value)
    Base64.urlsafe_encode64(value.is_a?(String) ? value : value.to_json, padding: false)
  end

  def refuse(text)
    expect { described_class.load(text) }.to raise_error(described_class::Invalid), "took #{text.inspect}"
  end

  it 'comes back as it was, in the same order' do
    loaded = described_class.load(described_class.dump(positions, [7, 5]))

    expect(loaded).to eq(positions: positions, passed: [7, 5])
    expect(loaded[:positions].keys).to eq(positions.keys)
    expect(described_class.load(described_class.dump(positions))).to eq(positions: positions, passed: [])
  end

  it 'refuses anything of another shape' do
    ['not base64!', pack('not json'), pack("\xFF\xFE".b), pack([]), pack({}), pack('null'), pack([5]), pack([[['key', nil]]]),
     pack([[['key', nil]], [], []]), { 'a' => 'b' }].each { |text| refuse(text) }
    [5, [], [5], [[]], [['key']], [['key', 5]], [['key', '']], [['key', 'a' * 2001]], [['key', nil, 5]], [['key', nil, '5', 'id']],
     [['key', nil, 5, 6]], [['key', nil, 5, 'id', 'more']], [[5, nil]]].each { |entries| refuse(pack([entries, []])) }
  end

  it 'takes a limited number of ids beside the listings, and nothing but ids' do
    [nil, 5, { 'a' => 1 }, ['5'], [1.5], [nil], [[5]], (1..201).to_a].each { |passed| refuse(pack([[['key', nil]], passed])) }

    expect(described_class.load(pack([[['key', nil]], (1..200).to_a]))[:passed].size).to eq(200)
  end
end
