# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_connection_stubs')

# An event of a WhatsApp Cloud number is taken only with Meta's signature over
# the very bytes that came, made with a secret this helpdesk knows for it.
RSpec.describe 'Signatures of WhatsApp events', type: :request do
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let!(:channel) { create_connected_number(account) }
  let(:body) { event_of(channel) }
  let(:secret) { WhatsappConnectionStubs::SECRET }

  before { use_installation_secrets }

  def event_of(channel, text: 'Hello', **outside)
    value = { metadata: { display_phone_number: channel.phone_number.delete('+'), phone_number_id: channel.provider_config['phone_number_id'] },
              messages: [{ from: '380501234567', id: 'wamid.1', timestamp: '1766500000', type: 'text', text: { body: text } }] }
    { object: 'whatsapp_business_account', entry: [{ id: '1', changes: [{ field: 'messages', value: value }] }], **outside }.to_json
  end

  def signature(body, secret)
    "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', secret, body)}"
  end

  # The answer, and how many events went on to be worked through.
  def deliver(body, signed: nil, to: channel, headers: {})
    headers = { 'CONTENT_TYPE' => 'application/json', 'X-Hub-Signature-256' => signed && signature(body, signed), **headers }.compact
    taken = -> { enqueued_jobs.count { |job| job['job_class'] == 'Webhooks::WhatsappEventsJob' } }
    before = taken.call
    post "/webhooks/whatsapp/#{to.is_a?(String) ? to : to.phone_number}", params: body, headers: headers
    [response.status, taken.call - before]
  end

  it "takes an event signed with the number's own app secret" do
    expect(deliver(body, signed: secret)).to eq([200, 1])
  end

  it "takes an event signed with a secret of the installation's own Meta apps" do
    use_installation_secrets(facebook: 'facebook-app', whatsapp: 'whatsapp-app')

    expect(deliver(body, signed: 'facebook-app')).to eq([200, 1])
    expect(deliver(body, signed: 'whatsapp-app')).to eq([200, 1])
  end

  it 'refuses an event without a signature, with a wrong or a malformed one' do
    use_installation_secrets(facebook: 'facebook-app')

    expect(deliver(body)).to eq([401, 0])
    expect(deliver(body, signed: 'another-secret')).to eq([401, 0])
    expect(deliver(body, signed: '')).to eq([401, 0])
    ['', 'sha256=', "sha1=#{OpenSSL::HMAC.hexdigest('SHA1', secret, body)}", signature(body, secret).delete_prefix('sha256=')].each do |header|
      expect(deliver(body, headers: { 'X-Hub-Signature-256' => header })).to eq([401, 0])
    end
  end

  it 'refuses a signed event that was changed by one byte' do
    signed = signature(body, secret)
    changed = body.sub('Hello', 'Hallo')

    expect(changed.bytesize).to eq(body.bytesize)
    expect(deliver(changed, headers: { 'X-Hub-Signature-256' => signed })).to eq([401, 0])
    expect(deliver("#{body} ", headers: { 'X-Hub-Signature-256' => signed })).to eq([401, 0])
    expect(deliver(body, headers: { 'X-Hub-Signature-256' => signed })).to eq([200, 1])
  end

  it "refuses an event for this number signed with another shop's secret" do
    other = create_connected_number(create(:account), phone: '+380441112244', phone_number_id: '2', app_secret: 'secret-of-another-app')

    expect(deliver(body, signed: 'secret-of-another-app')).to eq([401, 0])
    expect(deliver(body, signed: 'secret-of-another-app', to: other)).to eq([401, 0])
    expect(deliver(event_of(other), signed: 'secret-of-another-app', to: other)).to eq([200, 1])
  end

  %w[manual_setup_v2 embedded_signup manual].push(nil).each do |source|
    it "refuses unsigned events of a number from #{source || 'nowhere known'} that has no app secret, in every shape" do
      bare = create_connected_number(account, phone: '+380441112255', phone_number_id: '3', app_secret: nil, source: source)
      message = { from: '380501234567', id: 'wamid.2', type: 'text', text: { body: 'Hi' } }
      direct = { contacts: [{ wa_id: '380501234567' }], messages: [message] }.to_json

      [event_of(bare), direct, '{}'].each { |unsigned| expect(deliver(unsigned, to: bare)).to eq([401, 0]) }
      expect(deliver(event_of(bare), signed: secret, to: bare)).to eq([401, 0])
      expect(deliver('{}', to: '+15550000000')).to eq([401, 0])
    end
  end

  it 'does not let an unsigned event in through the address of a 360dialog number, which has no signatures' do
    dialog = create_connected_number(account, phone: '+380441112266', provider: 'default')

    expect(deliver(body, to: dialog)).to eq([401, 0])
    expect(deliver('{"messages":[]}', to: dialog)).to eq([200, 1])
  end

  it "answers Meta's verification of the address as before" do
    get "/webhooks/whatsapp/#{channel.phone_number}", params: { 'hub.challenge' => '42', 'hub.verify_token' => 'verify-token' }
    expect(response.parsed_body).to eq(42)

    get "/webhooks/whatsapp/#{channel.phone_number}", params: { 'hub.challenge' => '42', 'hub.verify_token' => 'other' }
    expect(response).to have_http_status(:unauthorized)
  end

  it 'notes that the installation signs for a number connected before the secret was asked for, once' do
    use_installation_secrets(facebook: 'facebook-app')
    old = create_connected_number(account, phone: '+380441112277', phone_number_id: '4', app_secret: nil)
    shown = -> { Channel::Whatsapp.find(old.id).provider_config_for_dashboard['app_secret_saved'] }

    deliver(event_of(old), to: old)
    expect(shown.call).to be(false)
    expect(deliver(event_of(old), signed: 'facebook-app', to: old)).to eq([200, 1])
    expect(shown.call).to be(true)
    expect(Channel::Whatsapp.find(old.id).provider_config).to include('api_key' => WhatsappConnectionStubs::TOKEN, 'phone_number_id' => '4')
    expect { deliver(event_of(old), signed: 'facebook-app', to: old) }.not_to(change { stored_config(old) })
    expect { deliver(body, signed: secret) }.not_to(change { stored_config(channel) })
  end

  it 'lets browsers read the inbox again once it is known that the installation signs' do
    use_installation_secrets(facebook: 'facebook-app')
    old = create_connected_number(account, phone: '+380441112277', phone_number_id: '4', app_secret: nil)
    before = '0000000000'
    Redis::Alfred.delete("idb-cache-key-account-#{account.id}-inbox")

    deliver(event_of(old), to: old)
    expect(account.cache_keys[:inbox]).to eq(before)
    deliver(event_of(old), signed: 'facebook-app', to: old)
    expect(account.cache_keys[:inbox]).not_to eq(before)
  end

  it 'takes nothing of the WhatsApp Business app into the helpdesk' do
    echo = { object: 'whatsapp_business_account',
             entry: [{ changes: [{ field: 'smb_message_echoes',
                                   value: { metadata: { display_phone_number: '380441112233', phone_number_id: WhatsappConnectionStubs::NUMBER },
                                            message_echoes: [{ from: '380441112233', to: '380501234567', id: 'wamid.3', timestamp: '1766500000',
                                                               type: 'text', text: { body: 'From the phone' } }] } }] }] }.to_json

    expect { perform_enqueued_jobs { deliver(echo, signed: secret) } }.not_to change(Message, :count)
    expect(response).to have_http_status(:ok)
    expect(channel.inbox.conversations.count).to eq(0)
  end
end
