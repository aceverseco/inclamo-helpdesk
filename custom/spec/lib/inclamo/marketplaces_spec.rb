# frozen_string_literal: true

require 'rails_helper'
require 'open3'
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

    it 'leaves out a platform whose application is not set, or only half of it, and logs it once' do
      described_class.instance_variable_get(:@reported).delete(%w[INCLAMO_MARKETPLACES olx])
      allow(Rails.logger).to receive(:warn)

      [{}, { OLX_UA_CLIENT_ID: '200001' }, { OLX_UA_CLIENT_SECRET: 'olx-secret-for-specs' }].each do |half|
        with_modified_env(OLX_UA_CLIENT_ID: nil, OLX_UA_CLIENT_SECRET: nil, **half) { expect(offered('olx,prom')).to eq(['prom']) }
      end
      with_modified_env(OLX_UA_CLIENT_ID: '200001', OLX_UA_CLIENT_SECRET: 'olx-secret-for-specs') { expect(offered('prom,olx')).to eq(%w[olx prom]) }

      expect(Rails.logger).to have_received(:warn).with(/INCLAMO_MARKETPLACES names "olx", whose application is not set/).once
      expect(Rails.logger).not_to have_received(:warn).with(/olx-secret/)
    end

    # In a process of its own, because this one has started already.
    it 'is gone through once at the start, so that the log names what is left out before anybody opens a page' do
      start = 'require "./config/application"; Rails.application.config.logger = Logger.new($stdout); Rails.application.initialize!'
      half = { 'RAILS_ENV' => 'test', 'INCLAMO_MARKETPLACES' => 'olx,prom', 'OLX_UA_CLIENT_ID' => '200001', 'OLX_UA_CLIENT_SECRET' => nil,
               'INCLAMO_MARKETPLACE_PUBLIC' => 'prom,rozetka' }

      written, status = Open3.capture2e(half, RbConfig.ruby, '-e', start, chdir: Rails.root.to_s)

      expect(status).to be_success, written
      expect(written.scan(/INCLAMO_MARKETPLACES names .*/)).to match([/\AINCLAMO_MARKETPLACES names "olx", whose application is not set/])
      expect(written.scan(/INCLAMO_MARKETPLACE_PUBLIC names .*/)).to match([/\AINCLAMO_MARKETPLACE_PUBLIC names "prom", whose public texts/])
    end
  end

  describe '.public_platforms' do
    def public_texts(value)
      with_modified_env(INCLAMO_MARKETPLACE_PUBLIC: value) { described_class.public_platforms }
    end

    it 'is empty without the setting, and has a platform only where its public texts can be read' do
      expect([public_texts(nil), public_texts(''), public_texts('*'), public_texts('prom')]).to all(eq([]))
      expect(public_texts(' Rozetka, prom')).to eq(['rozetka'])
    end

    it 'decides which lists of a shop are read, whatever is offered for connection' do
      shop = build(:inclamo_marketplace_connection, platform: 'rozetka')
      read = lambda do |value|
        with_modified_env(INCLAMO_MARKETPLACES: '', INCLAMO_MARKETPLACE_PUBLIC: value) { described_class.feeds(shop).map(&:key) }
      end

      expect([read.call(''), read.call('rozetka')]).to eq([%w[orders items], %w[orders items questions reviews]])
      expect(with_modified_env(INCLAMO_MARKETPLACE_PUBLIC: 'rozetka') { described_class.feeds(build(:inclamo_marketplace_connection)).map(&:key) })
        .to eq(described_class.adapter_class('prom').feeds(nil).map(&:key))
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

  it 'asks the platform of a saved shop through one door, which answers what the block does' do
    connection = create(:inclamo_marketplace_connection)

    answer = described_class.with_fresh_token(connection, purpose: :poll) { |adapter| [adapter.class, :answered] }

    expect(answer).to eq([described_class::Adapters::Prom, :answered])
    expect { described_class.with_fresh_token(connection, purpose: :other) { nil } }.to raise_error(ArgumentError)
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

  it 'knows an account by its number at the platform, without showing it' do
    one = described_class.account_digest('olx', 'ua:4501')

    expect(one).to match(/\A\h{64}\z/).and eq(described_class.account_digest('olx', 'ua:4501'))
    expect([one, described_class.account_digest('olx', 'ua:4502'), described_class.account_digest('prom', 'ua:4501')].uniq.size).to eq(3)
    expect(described_class.credential_digest('olx', { 'access_token' => 'x' })).to be_nil
  end

  it 'is come back to at an address of the installation' do
    ['https://helpdesk.example.com', ' https://helpdesk.example.com/ '].each do |address|
      with_modified_env(FRONTEND_URL: address) do
        expect(described_class.return_url('olx')).to eq('https://helpdesk.example.com/inclamo/olx/callback')
      end
    end
    expect(Rails.application.routes.recognize_path('/inclamo/olx/callback'))
      .to eq(controller: 'inclamo/marketplaces/callbacks', action: 'show', platform: 'olx')
  end

  it 'has no address of a stand-in outside the end-to-end environment' do
    with_modified_env(INCLAMO_MARKETPLACE_PROM_URL: 'http://stand-in.test', INCLAMO_E2E: nil) { expect(described_class.stand_in_url('prom')).to be_nil }
    with_modified_env(INCLAMO_MARKETPLACE_PROM_URL: ' ', INCLAMO_E2E: '1') { expect(described_class.stand_in_url('prom')).to be_nil }
    with_modified_env(INCLAMO_MARKETPLACE_PROM_URL: 'http://stand-in.test', INCLAMO_E2E: '1') do
      expect(described_class.stand_in_url('prom')).to eq('http://stand-in.test')
    end
  end
end
