# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_connection_stubs')

# The secrets of a WhatsApp number in the database, whichever way Chatwoot
# writes the column.
RSpec.describe Inclamo::WhatsappCloud::ProviderConfigType do
  let(:account) { create(:account) }
  let!(:channel) { create_connected_number(account) }

  def expect_encrypted(record = channel, api_key: WhatsappConnectionStubs::TOKEN)
    raw = stored_config(record)
    expect(raw.to_json).not_to include(api_key)
    expect(raw.values_at('api_key').all? { |value| ActiveRecord::Encryption.encryptor.encrypted?(value) }).to be(true)
    expect(Channel::Whatsapp.find(record.id).provider_config['api_key']).to eq(api_key)
  end

  def unvalidated(record)
    record.tap { |one| one.define_singleton_method(:validate_provider_config) { nil } }
  end

  it 'encrypts the secret keys, each on its own, and leaves the others as they are' do
    raw = stored_config(channel)

    expect(raw.slice('phone_number_id', 'business_account_id', 'source', 'webhook_verify_token'))
      .to eq('phone_number_id' => WhatsappConnectionStubs::NUMBER, 'business_account_id' => WhatsappConnectionStubs::WABA,
             'source' => 'manual_setup_v2', 'webhook_verify_token' => 'verify-token')
    WhatsappConnectionStubs::EVERY_SECRET.each { |secret| expect(raw.to_json).not_to include(secret) }
    expect(channel.provider_config).to include('api_key' => WhatsappConnectionStubs::TOKEN, 'app_secret' => WhatsappConnectionStubs::SECRET,
                                               'verification_pin' => WhatsappConnectionStubs::PIN)
  end

  it 'encrypts a new number, and one inserted past the model' do
    stub_request(:any, %r{\Ahttps://waba\.360dialog\.io/})
    number = account.whatsapp_channels.build(phone_number: '+380441112244', provider: 'default', provider_config: { api_key: 'new-dialog-key' })
    number.save!(validate: false)
    expect_encrypted(Channel::Whatsapp.find_by!(phone_number: '+380441112244'), api_key: 'new-dialog-key')

    row = { account_id: account.id, phone_number: '+380441112255', provider_config: { 'api_key' => 'inserted-key' } }
    Channel::Whatsapp.insert!(row) # rubocop:disable Rails/SkipsModelValidations
    expect_encrypted(Channel::Whatsapp.find_by!(phone_number: '+380441112255'), api_key: 'inserted-key')
  end

  it 'saves an edit in place, a merge and update_columns' do
    unvalidated(channel).provider_config['verification_pin'] = 111_222
    expect(channel.provider_config_changed?).to be(true)
    channel.save!
    expect(stored_config(channel).to_json).not_to include('111222')
    expect(channel.reload.provider_config['verification_pin']).to eq(111_222)

    channel.provider_config = channel.provider_config.merge('calling_enabled' => true)
    channel.save!(validate: false)
    expect(stored_config(channel)['calling_enabled']).to be(true)
    expect_encrypted

    channel.update_columns(provider_config: channel.provider_config.merge('api_key' => 'column-key')) # rubocop:disable Rails/SkipsModelValidations
    expect(channel.provider_config['api_key']).to eq('column-key')
    expect_encrypted(api_key: 'column-key')

    Channel::Whatsapp.where(id: channel.id).update_all(provider_config: { 'api_key' => 'relation-key' }) # rubocop:disable Rails/SkipsModelValidations
    expect_encrypted(api_key: 'relation-key')
  end

  it 'counts as changed only what really changes, though no two encryptions are alike' do
    before = stored_config(channel)
    channel.provider_config.values
    channel.provider_config = channel.provider_config.dup
    expect(channel.provider_config_changed?).to be(false)
    expect { unvalidated(channel).save! }.not_to(change { stored_config(channel) })

    channel.provider_config = channel.provider_config.merge('source' => 'manual')
    expect(channel.provider_config_change.map { |config| config['api_key'] }.uniq).to eq([WhatsappConnectionStubs::TOKEN])
    expect(channel.provider_config_was['source']).to eq('manual_setup_v2')
    channel.save!
    expect(channel.saved_change_to_provider_config.map { |config| config['source'] }).to eq(%w[manual_setup_v2 manual])
    expect(channel.provider_config_changed?).to be(false)
    expect(stored_config(channel)['api_key']).not_to eq(before['api_key'])
    channel.restore_attributes
    expect_encrypted
  end

  it 'copies a channel with readable secrets' do
    stub_whatsapp_meta
    copy = channel.dup
    expect(copy.provider_config).to eq(channel.provider_config)
    copy.phone_number = '+380441112266'
    copy.save!(validate: false)

    expect_encrypted(copy)
  end

  it 'reads a value stored before, and encrypts it with the next change' do
    plain = whatsapp_config(verification_pin: 482_913).stringify_keys
    Channel::Whatsapp.where(id: channel.id).update_all(['provider_config = ?::jsonb', plain.to_json])
    old = unvalidated(Channel::Whatsapp.find(channel.id))

    expect(old.provider_config).to eq(plain)
    expect(old.changed?).to be(false)
    old.provider_config['source'] = 'manual'
    old.save!
    expect_encrypted(old)
  end

  it 'keeps missing and empty secrets as they are, and a configuration that is no object' do
    channel.update_columns(provider_config: { 'api_key' => '', 'app_secret' => nil }) # rubocop:disable Rails/SkipsModelValidations
    expect(stored_config(channel)).to eq('api_key' => '', 'app_secret' => nil)

    channel.update_columns(provider_config: nil) # rubocop:disable Rails/SkipsModelValidations
    expect(Channel::Whatsapp.find(channel.id).provider_config).to be_nil
  end

  it 'reads a secret encrypted with other keys as one that is not set, and says so in the log' do
    sealed = seal_with_other_keys(channel, 'api_key')
    allow(Rails.logger).to receive(:warn)
    old = Channel::Whatsapp.find(channel.id)

    expect(old.provider_config).to include('api_key' => nil, 'app_secret' => WhatsappConnectionStubs::SECRET, 'source' => 'manual_setup_v2')
    expect(old.provider_config_for_dashboard).to include('api_key_saved' => false, 'app_secret_saved' => true)
    expect(Rails.logger).to have_received(:warn).with(/api_key of a WhatsApp number cannot be read/).at_least(:once)
    expect(Rails.logger).not_to have_received(:warn).with(/#{Regexp.escape(sealed['api_key'].slice(10, 20))}/)

    # Looking at it is no change of it: with the right keys it opens again.
    unvalidated(old).update!(phone_number: '+380441112299')
    expect(stored_config(channel)).to eq(sealed)
  end

  it 'writes plain values, as Chatwoot does, on an installation without encryption keys' do
    allow(Chatwoot).to receive(:encryption_configured?).and_return(false)
    plain = create_connected_number(account, phone: '+380441112277', phone_number_id: '2')

    expect(stored_config(plain)['api_key']).to eq(WhatsappConnectionStubs::TOKEN)
    expect(plain.provider_config['api_key']).to eq(WhatsappConnectionStubs::TOKEN)
  end

  describe "Chatwoot's own readers" do
    let(:finder) { { display_phone_number: '+380 44 111-22-33', phone_number_id: WhatsappConnectionStubs::NUMBER } }

    it 'finds the channel of an event' do
      expect(Whatsapp::WebhookChannelFinderService.new(**finder).perform).to eq(channel)
      expect(Whatsapp::WebhookChannelFinderService.new(**finder, phone_number_id: '1').perform).to be_nil
    end

    it 'finds a number and a business account in SQL' do
      sibling = create_connected_number(account, phone: '+380441112288', phone_number_id: '2', calling_enabled: true)
      setup = Whatsapp::WebhookSetupService.new(channel)
      validation = Whatsapp::ManualSetupValidationService.new(waba_id: 'x', phone_number_id: WhatsappConnectionStubs::NUMBER, access_token: 'x')

      expect(Channel::Whatsapp.exists?(["provider_config->>'phone_number_id' = ?", '2'])).to be(true)
      expect { validation.send(:verify_uniqueness!, { 'display_phone_number' => '+1' }) }.to raise_error(ArgumentError, /already used/)
      expect(setup.send(:calls_enabled_on_waba?)).to be(true)
      expect(Whatsapp::WebhookTeardownService.new(channel).send(:waba_sibling_exists?, WhatsappConnectionStubs::WABA)).to be(true)
      sibling.update_columns(provider_config: {}) # rubocop:disable Rails/SkipsModelValidations
      expect(setup.send(:calls_enabled_on_waba?)).to be(false)
    end
  end

  it 'shows no secret when the channel is printed or serialized' do
    [channel.inspect, channel.to_json, channel.serializable_hash.to_s].each do |shown|
      WhatsappConnectionStubs::EVERY_SECRET.each { |secret| expect(shown).not_to include(secret) }
    end
    expect(channel.serializable_hash['provider_config']).to include('phone_number_id' => WhatsappConnectionStubs::NUMBER, 'api_key_saved' => true)
  end
end
