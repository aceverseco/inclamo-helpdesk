# frozen_string_literal: true

# Meta, as connecting a WhatsApp number sees it: one business account with one
# number, a token, and the secret of the app that issued it. Every id, number,
# token and secret is made up.
module WhatsappConnectionStubs
  WABA = '100200300400500'
  NUMBER = '600700800900100'
  PHONE = '+380441112233'
  TOKEN = 'EAAtokenOfTheMerchantsApp0001'
  SECRET = 'secret-of-the-merchants-app'
  PIN = 482_913
  EVERY_SECRET = [TOKEN, SECRET, PIN.to_s].freeze
  JSON_HEADERS = { 'Content-Type' => 'application/json' }.freeze

  # `secrets`: those of the app that issued the token, one in truth. `refusals`:
  # { 'me/permissions' => [status, body] } in place of the usual answer.
  def stub_whatsapp_meta(secrets: [SECRET], in_business_app: false, refusals: {}, number: NUMBER)
    stub_request(:any, %r{\Ahttps://graph\.facebook\.com/}).to_return do |request|
      path = request.uri.path[%r{\A/v[\d.]+/(.*)\z}, 1]
      query = request.uri.query_values.to_h
      status, body = refusals[path] || refusals["#{path}?#{query['fields']}"] || meta_answer(request, path, query, secrets, in_business_app, number)
      { status: status, body: body.is_a?(String) ? body : body.to_json, headers: JSON_HEADERS }
    end
  end

  def meta_answer(request, path, query, secrets, in_business_app, number) # rubocop:disable Metrics/ParameterLists
    case path
    when 'me' then proof_answer(request, query, secrets)
    when 'me/permissions' then [200, { data: [{ permission: 'whatsapp_business_messaging', status: 'granted' }] }]
    when "#{WABA}/phone_numbers" then [200, { data: [{ id: number, display_phone_number: '+380 44 111 22 33', verified_name: 'Example Boots' }] }]
    when "#{WABA}/message_templates" then [200, { data: [] }]
    when "#{WABA}/subscribed_apps" then [200, request.method == :get ? { data: [{ id: 'app' }] } : { success: true }]
    when WABA then [200, { id: WABA, name: 'Example Boots' }]
    when number then number_answer(query, in_business_app, number)
    else [404, { error: { message: "Unknown path #{path}", code: 803 } }]
    end
  end

  # Meta refuses a proof made with another app's secret, whoever asks.
  def proof_answer(request, query, secrets)
    token = request.headers['Authorization'].delete_prefix('Bearer ')
    right = secrets.map { |secret| OpenSSL::HMAC.hexdigest('SHA256', secret, token) }
    return [200, { id: 'person' }] if right.include?(query['appsecret_proof'])

    [400, { error: { message: 'Invalid appsecret_proof provided in the API argument', type: 'GraphMethodException', code: 100 } }]
  end

  def number_answer(query, in_business_app, number)
    facts = { id: number, status: 'CONNECTED', code_verification_status: 'VERIFIED', is_on_biz_app: in_business_app, platform_type: 'CLOUD_API',
              display_phone_number: '+380 44 111 22 33', throughput: { level: 'STANDARD' } }
    query['fields'] == 'is_on_biz_app' ? [200, facts.slice(:id, :is_on_biz_app)] : [200, { success: true, **facts }]
  end

  def asked_of_meta(path)
    a_request(:any, %r{\Ahttps://graph\.facebook\.com/v[\d.]+/#{path}(?:\?|\z)})
  end

  # The secrets of the installation's own Meta apps.
  def use_installation_secrets(facebook: nil, whatsapp: nil)
    allow(GlobalConfigService).to receive(:load).and_call_original
    allow(GlobalConfigService).to receive(:load).with('FB_APP_SECRET', '').and_return(facebook.to_s)
    allow(GlobalConfigService).to receive(:load).with('WHATSAPP_APP_SECRET', nil).and_return(whatsapp)
  end

  def whatsapp_config(**facts)
    { api_key: TOKEN, app_secret: SECRET, phone_number_id: NUMBER, business_account_id: WABA, source: 'manual_setup_v2', **facts }.compact
  end

  # A connected number, past Meta's checks; `facts` of its configuration.
  def create_connected_number(account, phone: PHONE, provider: 'whatsapp_cloud', **facts)
    channel = create(:channel_whatsapp, account: account, phone_number: phone, provider: provider, sync_templates: false,
                                        validate_provider_config: false)
    config = whatsapp_config(verification_pin: PIN, webhook_verify_token: 'verify-token', **facts).stringify_keys
    channel.update_columns(provider_config: config) # rubocop:disable Rails/SkipsModelValidations
    Channel::Whatsapp.find(channel.id)
  end

  # The secrets as another installation, or this one before its keys were
  # changed, encrypted them. Answers the column as it then is.
  def seal_with_other_keys(channel, *names)
    keys = ActiveRecord::Encryption::DerivedSecretKeyProvider.new('the keys of another installation')
    sealed = names.index_with { |name| ActiveRecord::Encryption.encryptor.encrypt(channel.provider_config[name].to_json, key_provider: keys) }
    stored_config(channel).merge(sealed).tap do |config|
      Channel::Whatsapp.where(id: channel.id).update_all(['provider_config = ?::jsonb', config.to_json])
    end
  end

  # The column as PostgreSQL holds it.
  def stored_config(channel)
    JSON.parse(Channel::Whatsapp.connection.select_value("SELECT provider_config FROM channel_whatsapp WHERE id = #{channel.id}"))
  end
end

RSpec.configure { |config| config.include WhatsappConnectionStubs }
