# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_connection_stubs')
require Rails.root.join('custom/db/migrate/20261224200000_encrypt_whatsapp_channel_secrets')
require Rails.root.join('custom/db/migrate/20261224200100_drop_cached_whatsapp_inboxes')

RSpec.describe 'The migrations of WhatsApp secrets' do # rubocop:disable RSpec/DescribeClass
  let(:channel) { create_connected_number(create(:account)) }
  let(:plain) { whatsapp_config(verification_pin: 482_913, webhook_verify_token: 'verify-token').stringify_keys }

  def store(config, record = channel)
    Channel::Whatsapp.where(id: record.id).update_all(['provider_config = ?::jsonb', config.to_json])
  end

  def quietly(&)
    ActiveRecord::Migration.suppress_messages(&)
  end

  def migrate(direction)
    quietly { EncryptWhatsappChannelSecrets.new.migrate(direction) }
  end

  def readable
    Channel::Whatsapp.find(channel.id).provider_config
  end

  it 'encrypts what was stored before, changes nothing else, and can run twice' do
    store(plain)
    facts = Channel::Whatsapp.find(channel.id).attributes.except('provider_config')

    migrate(:up)
    WhatsappConnectionStubs::EVERY_SECRET.each { |secret| expect(stored_config(channel).to_json).not_to include(secret) }
    expect(readable).to eq(plain)
    migrate(:up)

    expect(readable).to eq(plain)
    expect(Channel::Whatsapp.find(channel.id).attributes.except('provider_config')).to eq(facts)
    expect(a_request(:any, /graph/)).not_to have_been_made
  end

  it 'writes plain values again when it is undone' do
    store(plain)
    migrate(:up)
    migrate(:down)

    expect(stored_config(channel)).to eq(plain)
    expect(readable).to eq(plain)
  end

  it 'leaves the rows as they are without encryption keys' do
    store(plain)
    allow(Chatwoot).to receive(:encryption_configured?).and_return(false)
    migrate(:up)

    expect(stored_config(channel)).to eq(plain)
  end

  it 'goes on past an empty configuration and one that these keys do not open' do
    empty = create_connected_number(channel.account, phone: '+380441112244', phone_number_id: '2')
    Channel::Whatsapp.where(id: empty.id).update_all('provider_config = NULL')
    sealed = seal_with_other_keys(channel, 'api_key')
    last = create_connected_number(channel.account, phone: '+380441112255', phone_number_id: '3')
    store(plain, last)
    migrate(:up)

    expect(stored_config(channel)).to eq(sealed)
    expect(stored_config(last)['api_key']).not_to eq(plain['api_key'])

    migrate(:down)
    expect(stored_config(channel)).to eq(sealed)
    expect(stored_config(last)).to eq(plain)
  end

  it 'gives the accounts with a WhatsApp inbox a new cache key, and no other' do
    other = create(:account)
    [channel.account, other].each { |account| Redis::Alfred.delete("idb-cache-key-account-#{account.id}-inbox") }

    quietly { DropCachedWhatsappInboxes.new.migrate(:up) }

    expect(channel.account.cache_keys[:inbox]).not_to eq('0000000000')
    expect(other.cache_keys[:inbox]).to eq('0000000000')
  end
end
