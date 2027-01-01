# frozen_string_literal: true

# WhatsApp numbers of the Cloud API as the helpdesk's specs see them: a number
# connected here, the events Meta sends about it, and its answers to a send.
module WhatsappEventStubs
  GRAPH = 'https://graph.facebook.com'
  JSON_HEADERS = { 'Content-Type' => 'application/json' }.freeze
  BUYER = '380501234567'

  # `phone_number_id` is set past the factory, which gives every number one.
  def create_whatsapp_number(account: create(:account), phone_number: '+380441112233', phone_number_id: 'number-1', **attributes)
    channel = create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', phone_number: phone_number,
                                        sync_templates: false, validate_provider_config: false, **attributes)
    config = channel.provider_config.merge('phone_number_id' => phone_number_id, 'api_key' => 'EAAtokenOfTheNumber0001', 'app_secret' => 'a' * 32)
    channel.update_columns(provider_config: config) # rubocop:disable Rails/SkipsModelValidations
    Channel::Whatsapp.find(channel.id)
  end

  def text_message(id, body = "Text of #{id}", from: BUYER)
    { from: from, id: id, timestamp: '1766500000', type: 'text', text: { body: body } }
  end

  def failed_status(id, code: 131_031, title: 'Business Account locked')
    { id: id, status: 'failed', timestamp: '1766500001', recipient_id: BUYER, errors: [{ code: code, title: title }] }
  end

  # What Meta says under one number. The senders are listed as contacts.
  def whatsapp_value(channel, messages: [], statuses: [], contacts: nil)
    contacts ||= messages.pluck(:from).compact.uniq.map { |from| { wa_id: from, profile: { name: "Buyer #{from.last(4)}" } } }
    {
      messaging_product: 'whatsapp',
      metadata: { display_phone_number: channel.phone_number.delete('+'), phone_number_id: channel.provider_config['phone_number_id'] },
      contacts: contacts, messages: messages, statuses: statuses
    }.compact_blank
  end

  # An event as the webhook hands it to the job.
  def whatsapp_event(*values, phone_number: nil, field: 'messages')
    { object: 'whatsapp_business_account', phone_number: phone_number,
      entry: values.map { |value| { id: 'business-1', changes: [{ field: field, value: value }] } } }.compact.with_indifferent_access
  end

  def stub_whatsapp_send(channel, status: 200, body: { messages: [{ id: 'wamid.sent' }] }, headers: JSON_HEADERS)
    stub_request(:post, whatsapp_messages_address(channel))
      .to_return(status: status, body: body.is_a?(String) ? body : body.to_json, headers: headers)
  end

  def whatsapp_messages_address(channel)
    %r{\A#{GRAPH}/v[\d.]+/#{channel.provider_config['phone_number_id']}/messages\z}
  end

  # The locks of messages last a day, longer than an example. They are looked up
  # first and deleted then: the Redis of the specs passes keys over when some are
  # deleted while it goes through more than a hundred.
  def forget_whatsapp_locks
    keys = ['MESSAGE_SOURCE_KEY::*', 'WHATSAPP_MESSAGE*'].flat_map { |match| Redis::Alfred.with { |redis| redis.scan_each(match: match).to_a } }
    keys.each { |key| Redis::Alfred.delete(key) }
  end
end
