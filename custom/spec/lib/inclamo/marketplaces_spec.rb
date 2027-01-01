# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

RSpec.describe Inclamo::Marketplaces do
  describe '.offered' do
    def offered(value)
      with_modified_env(INCLAMO_MARKETPLACES: value) { described_class.offered }
    end

    it 'is empty without the setting' do
      expect([offered(nil), offered(''), offered(' , ')]).to all(eq([]))
      with_modified_env(INCLAMO_MARKETPLACES: nil) { expect(described_class).not_to be_offered('prom') }
    end

    it 'takes the keys with spaces, in any case and named twice' do
      expect(offered(' Prom ,,prom ')).to eq(['prom'])
      with_modified_env(INCLAMO_MARKETPLACES: 'prom') { expect(described_class).to be_offered('prom') }
    end

    it 'has no word for all' do
      expect(offered('*')).to eq([])
    end

    it 'ignores a key it does not know and logs it once' do
      allow(Rails.logger).to receive(:warn)

      # Once in the life of the process, so the key is named in no other spec.
      3.times { expect(offered('prom,market-of-this-example')).to eq(['prom']) }

      expect(Rails.logger).to have_received(:warn).with(/INCLAMO_MARKETPLACES names "market-of-this-example"/).once
    end
  end

  it 'finds each adapter by the key it names itself with, in alphabetical order' do
    expect(described_class.keys).to eq(described_class.keys.sort)
    expect(described_class.keys.map { |key| described_class.adapter_class(key).key }).to eq(described_class.keys)
    expect(described_class.adapter_class('no-such-market')).to be_nil
  end

  it 'gives an adapter for one piece of work, and only for work it knows' do
    connection = build(:inclamo_marketplace_connection)

    expect(described_class.adapter(connection, purpose: :check)).to be_a(described_class::Adapters::Prom)
    expect { described_class.adapter(connection, purpose: :other) }.to raise_error(ArgumentError)
  end

  describe '.credential_digest' do
    include_context 'with the test marketplace'

    def digest(credentials, platform: 'prom')
      described_class.credential_digest(platform, credentials)
    end

    it 'is the same for the same key, however it was pasted, and does not show it' do
      one = digest({ 'token' => 'key-for-specs' })

      expect(one).to match(/\A\h{64}\z/)
      expect(digest({ token: " key-for-specs\n" })).to eq(one)
      expect(one).not_to eq(Digest::SHA256.hexdigest('key-for-specs'))
    end

    it 'differs for another key, for another platform and with another secret of the installation' do
      one = digest({ 'token' => 'key-for-specs' })
      generator = ActiveSupport::KeyGenerator.new('another-secret', iterations: 1)
      allow(Rails.application).to receive(:key_generator).and_return(generator)
      elsewhere = digest({ 'token' => 'key-for-specs' })
      allow(Rails.application).to receive(:key_generator).and_call_original

      expect([one, elsewhere, digest({ 'token' => 'other-key' }), digest({ 'token' => 'key-for-specs' }, platform: 'test')].uniq.size).to eq(4)
    end

    it 'counts only what the form asks for, and is nil without it' do
      expect(digest({ 'token' => 'key-for-specs', 'other' => '1' })).to eq(digest({ 'token' => 'key-for-specs' }))
      expect([digest(nil), digest({}), digest({ 'token' => ' ' }), digest({ 'other' => '1' })]).to all(be_nil)
      expect(digest({ 'token' => 'key-for-specs' }, platform: 'no-such-market')).to be_nil
    end
  end

  it 'has no address of a stand-in outside the end-to-end environment' do
    with_modified_env(INCLAMO_MARKETPLACE_PROM_URL: 'http://stand-in.test', INCLAMO_E2E: nil) { expect(described_class.stand_in_url('prom')).to be_nil }
    with_modified_env(INCLAMO_MARKETPLACE_PROM_URL: ' ', INCLAMO_E2E: '1') { expect(described_class.stand_in_url('prom')).to be_nil }
    with_modified_env(INCLAMO_MARKETPLACE_PROM_URL: 'http://stand-in.test', INCLAMO_E2E: '1') do
      expect(described_class.stand_in_url('prom')).to eq('http://stand-in.test')
    end
  end
end
