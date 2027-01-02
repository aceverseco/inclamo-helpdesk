# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_calls')

# What the base class answers for a platform that says nothing of its own.
RSpec.describe Inclamo::Marketplaces::Adapter do
  let(:values) { Inclamo::Marketplaces::Values }
  let(:adapter) { described_class.new(build(:inclamo_marketplace_connection), purpose: :reply) }

  def unit(text: nil, files: [])
    values::Unit.new(kind: :text, text: text, files: files)
  end

  def file(name, size)
    values::RemoteFile.new(name: name, content_type: 'image/png', size: size, ref: nil)
  end

  it 'has the documented defaults' do
    expect(described_class).to have_attributes(author_roles?: true, thread_ids_unique?: false, oauth?: false, renew_ahead: 120)
    expect(described_class).to have_attributes(reopens?: false, key_days: nil, time_zone: 'UTC', missing_setting: 'whose application is not set')
    expect(described_class.settle_after(:unknown)).to eq([15, 45, 120])
    expect(adapter.keep_alive).to be_nil
  end

  it 'is called in each language as people write it there, else by its one name' do
    platforms = Inclamo::Marketplaces::Adapters

    expect(%w[en uk fr].map { |locale| platforms::Monomarket.title_in(locale) }).to eq(%w[monomarket monoмаркет monomarket])
    expect(%w[en uk].map { |locale| platforms::Epicentr.title_in(locale) }).to eq(%w[Epicentr Епіцентр])
    expect(%w[en uk].map { |locale| platforms::Prom.title_in(locale) }).to eq(%w[Prom.ua Prom.ua])
  end

  # Further on the name would need an ending.
  it 'is called so in a sentence that begins with it, and by its one name in any other' do
    platforms = Inclamo::Marketplaces::Adapters

    expect(platforms::Epicentr.title_for('%{platform} не відповідає.', 'uk')).to eq('Епіцентр')
    expect(platforms::Epicentr.title_for('Діалог на %{platform} закрито.', 'uk')).to eq('Epicentr')
    expect(['%{platform}: %{text}', 'Див. %{platform}'].map { |sentence| platforms::Prom.title_for(sentence, 'uk', 'bigl') }).to eq(%w[Bigl Bigl])
  end

  it 'knows by its `keep_alive` whether a key dies without use' do
    keeps = Class.new(described_class) { def keep_alive = nil }

    expect(described_class).to have_attributes(key_dies_unused?: false)
    expect([keeps, Class.new(keeps)]).to all(have_attributes(key_dies_unused?: true))
  end

  it 'knows by its `list` whether the dialogs of a platform are read' do
    reads = Class.new(described_class) { def list(_feed, cursor:) = cursor }

    expect(described_class).to have_attributes(reading_not_built?: true)
    expect([reads, Class.new(reads)]).to all(have_attributes(reading_not_built?: false))
  end

  it 'cannot send until it has a way to deliver' do
    can = Class.new(described_class) { def deliver(_thread, _unit) = nil }

    expect(described_class).to have_attributes(replies_not_built?: true, reopens?: false)
    expect([can, Class.new(can)]).to all(have_attributes(replies_not_built?: false))
    expect { adapter.plan(nil) }.to raise_error(NotImplementedError)
    expect { adapter.deliver(nil, nil) }.to raise_error(NotImplementedError)
  end

  it 'answers for no platform' do
    %i[key title counterpart credential_fields rules requests_per_minute].each do |fact|
      expect { described_class.public_send(fact) }.to raise_error(NotImplementedError)
    end
    expect { adapter.check }.to raise_error(NotImplementedError)
  end

  # Every call goes past the budget: a platform with the smallest one shows it.
  describe 'a call' do
    include_context 'with no marketplace calls counted'

    let(:platform) do
      Class.new(described_class) do
        const_set(:BASE_URL, 'https://market.example/api')
        def self.key = 'small'
        def self.requests_per_minute = 2

        def look(**) = request(:get, '/look', right: :chat, **).json
        def fetch(ref) = download(Inclamo::Marketplaces::Values::RemoteFile.new(name: 'a', content_type: nil, size: nil, ref: ref), &:read)
      end
    end
    let(:connection) { create(:inclamo_marketplace_connection) }

    def answers(**)
      stub_request(:get, 'https://market.example/api/look').to_return(**)
    end

    def asking(purpose)
      platform.new(connection, purpose: purpose)
    end

    it 'is not made once the minute is used up, nor is a file fetched' do
      look = answers(body: '{}')
      2.times { asking(:reply).look }

      expect { asking(:reply).look }.to raise_error(Inclamo::Marketplaces::Error::OverBudget)
      expect { asking(:reply).fetch('https://files.example/a') }.to raise_error(Inclamo::Marketplaces::Error::OverBudget)
      expect(look).to have_been_requested.twice
    end

    it 'is not made again for a shop before the time the platform named with a 429' do
      look = answers(status: 429, headers: { 'Retry-After' => '3600' })

      2.times { expect { asking(:poll).look }.to raise_error(an_instance_of(Inclamo::Marketplaces::Error::Throttled)) }
      expect(look).to have_been_requested.once
      travel_to(3601.seconds.from_now) { expect { asking(:poll).look }.to raise_error(Inclamo::Marketplaces::Error::Throttled) }
      expect(look).to have_been_requested.twice
    end
  end

  # A platform may limit each of its methods, beside an address or in its place.
  describe 'a call of a method with a limit of its own' do
    include_context 'with no marketplace calls counted'

    let(:connection) { create(:inclamo_marketplace_connection) }
    let(:platform) do
      Class.new(described_class) do
        const_set(:BASE_URL, 'https://market.example/api')
        def self.key = 'limited'
        def self.requests_per_minute = nil

        def look(method) = request(:get, '/look', method_limit: [method, 5]).json
      end
    end

    # Of five a minute four are ours, and three of a reading.
    def looks(method, purpose = :poll)
      (1..9).count do
        platform.new(connection, purpose: purpose).look(method)
      rescue Inclamo::Marketplaces::Error::MethodOverBudget
        false
      end
    end

    it 'is held back by that limit alone, and not counted while the platform wants none' do
      look = stub_request(:get, 'https://market.example/api/look').to_return({ status: 429, headers: { 'Retry-After' => '60' } }, { body: '{}' })
      freeze_time
      expect { platform.new(connection, purpose: :poll).look(:list) }.to raise_error(Inclamo::Marketplaces::Error::Throttled)
      expect { looks(:list) }.to raise_error(an_instance_of(Inclamo::Marketplaces::Error::Throttled))

      travel(60.seconds)
      expect([looks(:list), looks(:read), looks(:list, :reply)]).to eq([3, 3, 1])
      expect(look).to have_been_requested.times(8)
    end
  end

  describe '#fingerprint' do
    it 'knows a text whatever became of its spaces' do
      expect(adapter.fingerprint(unit(text: "Good day!\n\n It is  in stock. "))).to eq(adapter.fingerprint(unit(text: 'Good day! It is in stock.')))
      expect(adapter.fingerprint(unit(text: 'Good day!'))).not_to eq(adapter.fingerprint(unit(text: 'Good day')))
    end

    it 'knows files by their names and sizes, and nothing by nothing' do
      one = adapter.fingerprint(unit(files: [file('lamp.png', 10)]))

      expect(adapter.fingerprint(unit(files: [file('lamp.png', 10)]))).to eq(one)
      expect(adapter.fingerprint(unit(files: [file('lamp.png', 11)]))).not_to eq(one)
      expect(adapter.fingerprint(unit(text: ' '))).to be_nil
    end
  end
end
