# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_connection_stubs')

# Connecting a WhatsApp Cloud number: the App secret is proved with Meta before
# there is an inbox, and a number of the WhatsApp Business app is refused,
# whichever way it comes in.
RSpec.describe 'Connecting a WhatsApp number', type: :request do
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let!(:administrator) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:base) { "/api/v1/accounts/#{account.id}" }
  let(:in_business_app) { 'This number is used in the WhatsApp Business app. Use another number.' }
  let(:details) do
    { waba_id: WhatsappConnectionStubs::WABA, phone_number_id: WhatsappConnectionStubs::NUMBER, access_token: WhatsappConnectionStubs::TOKEN,
      app_secret: WhatsappConnectionStubs::SECRET }
  end

  before { use_installation_secrets }

  def ask(verb, path, as: administrator, **params)
    public_send(verb, "#{base}/#{path}", params: params, headers: as.create_new_auth_token, as: :json)
    response.parsed_body
  end

  def preview(**changed) = ask(:post, 'whatsapp/manual/preview', **details, **changed)
  def connect(**changed) = ask(:post, 'whatsapp/manual/connect', **details, inbox_name: 'Boots', **changed)

  def expect_refused(code, message = nil)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body['error']).to eq(code)
    expect(response.parsed_body['message']).to(message ? eq(message) : be_present)
    expect(response.parsed_body['message']).not_to match(/ranslation missing/)
    expect(response.body).not_to include(WhatsappConnectionStubs::TOKEN, WhatsappConnectionStubs::SECRET)
    expect(account.whatsapp_channels.count + account.inboxes.count).to eq(0)
  end

  describe 'by hand' do
    it 'shows the number, then connects it with its secret and asks Meta only for messages' do
      stub_whatsapp_meta
      expect(preview).to include('verified_name' => 'Example Boots', 'phone_number_id' => WhatsappConnectionStubs::NUMBER)
      expect(response).to have_http_status(:ok)

      made = connect(access_token: " #{WhatsappConnectionStubs::TOKEN}\n", app_secret: "#{WhatsappConnectionStubs::SECRET} ")

      expect(response).to have_http_status(:created)
      expect(made).to include('webhook_setup' => true, 'webhook_error' => nil)
      channel = Inbox.find(made['id']).channel
      expect(channel.provider_config).to include('api_key' => WhatsappConnectionStubs::TOKEN, 'app_secret' => WhatsappConnectionStubs::SECRET,
                                                 'source' => 'manual_setup_v2')
      expect(stored_config(channel).to_json).not_to include(WhatsappConnectionStubs::TOKEN)
      expect(a_request(:post, "https://graph.facebook.com/v22.0/#{WhatsappConnectionStubs::WABA}/subscribed_apps")
        .with(body: { subscribed_fields: ['messages'] }.to_json)).to have_been_made
    end

    it 'connects on an installation without encryption keys too, and shows as little' do
      allow(Chatwoot).to receive(:encryption_configured?).and_return(false)
      stub_whatsapp_meta
      channel = Inbox.find(connect['id']).channel

      expect(response).to have_http_status(:created)
      expect(stored_config(channel)).to include('api_key' => WhatsappConnectionStubs::TOKEN, 'app_secret' => WhatsappConnectionStubs::SECRET)
      get "#{base}/inboxes/#{channel.inbox.id}", headers: administrator.create_new_auth_token
      expect(response.body).not_to include(WhatsappConnectionStubs::TOKEN, WhatsappConnectionStubs::SECRET)
    end

    it 'refuses a secret of another app, and nothing is connected' do
      stub_whatsapp_meta
      preview(app_secret: 'secret-of-another-app')
      expect_refused('app_secret_mismatch')
      connect(app_secret: 'secret-of-another-app')
      expect_refused('app_secret_mismatch')
    end

    it 'asks for the secret when none is given and the token is not of the installation' do
      use_installation_secrets(facebook: 'facebook-app', whatsapp: 'whatsapp-app')
      stub_whatsapp_meta
      [nil, '', ' '].each do |empty|
        preview(app_secret: empty)
        expect_refused('app_secret_required')
        connect(app_secret: empty)
        expect_refused('app_secret_required')
      end
    end

    %w[facebook whatsapp].each do |kind|
      it "needs no secret for a token of the installation's own #{kind} app, and stores none" do
        use_installation_secrets(facebook: 'facebook-app', whatsapp: 'whatsapp-app')
        stub_whatsapp_meta(secrets: ["#{kind}-app"])
        preview(app_secret: '')
        expect(response).to have_http_status(:ok)

        channel = Inbox.find(connect(app_secret: nil)['id']).channel
        expect(channel.provider_config).not_to have_key('app_secret')
        expect(stored_config(channel).to_json).not_to include("#{kind}-app")
        expect(channel.provider_config_for_dashboard).to include('app_secret_saved' => true)
        expect(channel.provider_config_for_dashboard).not_to have_key('app_secret_owner')
      end
    end

    it 'connects nothing while Meta does not answer about the secret' do
      ['', { error: { message: 'Please retry', code: 2 } }].each do |body|
        stub_whatsapp_meta(refusals: { 'me' => [500, body] })
        preview
        expect_refused('meta_unavailable')
        connect
        expect_refused('meta_unavailable')
      end
      stub_whatsapp_meta
      stub_request(:get, %r{/v25\.0/me\?}).to_timeout
      connect
      expect_refused('meta_unavailable')
    end

    it 'refuses a number of the WhatsApp Business app' do
      stub_whatsapp_meta(in_business_app: true)
      preview
      expect_refused('number_in_business_app', in_business_app)
      connect
      expect_refused('number_in_business_app', in_business_app)
    end

    it 'says it in Ukrainian to a Ukrainian account' do
      account.update!(locale: 'uk')
      stub_whatsapp_meta(in_business_app: true)

      expect(preview['message']).to eq('Цей номер використовується в застосунку WhatsApp Business. Візьміть інший номер.')
    end

    it 'connects a number Meta does not tell this about, but not while Meta is silent' do
      field = "#{WhatsappConnectionStubs::NUMBER}?is_on_biz_app"
      stub_whatsapp_meta(refusals: { field => [503, ''] })
      connect
      expect_refused('meta_unavailable')

      stub_whatsapp_meta(refusals: { field => [400, { error: { message: 'nonexisting field (is_on_biz_app)', code: 100 } }] })
      connect
      expect(response).to have_http_status(:created)
    end

    it "gives Meta's sentence and code, not its whole answer, and nothing secret" do
      written = StringIO.new
      allow(Rails).to receive(:logger).and_return(ActiveSupport::Logger.new(written))
      refusal = { error: { message: "Invalid OAuth access token #{WhatsappConnectionStubs::TOKEN}", code: 190, fbtrace_id: 'TRACE' } }
      stub_whatsapp_meta(refusals: { "#{WhatsappConnectionStubs::WABA}/phone_numbers" => [401, refusal] })

      expect(preview['message']).to eq('WABA phone numbers fetch failed: Invalid OAuth access token [FILTERED] (code 190)')
      expect(written.string).to include('Invalid OAuth access token')
      expect(written.string).not_to include(WhatsappConnectionStubs::TOKEN, WhatsappConnectionStubs::SECRET)

      stub_whatsapp_meta(refusals: { "#{WhatsappConnectionStubs::WABA}/phone_numbers" => [502, '<html>EAAsomethingElse01</html>'] })
      expect(preview['message']).to eq('WABA phone numbers fetch failed: HTTP 502')
    end

    it 'keeps the inbox when only the webhook could not be set, and says why in short' do
      refusal = { error: { message: 'No permission', code: 200 } }
      stub_whatsapp_meta(refusals: { "#{WhatsappConnectionStubs::WABA}/subscribed_apps" => [400, refusal] })
      made = connect

      expect(response).to have_http_status(:created)
      expect(made).to include('webhook_setup' => false,
                              'webhook_error' => 'Webhook setup failed: App subscription to WABA failed: No permission (code 200)')
    end

    it 'refuses a token with a strange character before it is sent anywhere' do
      ["EAAG\u200BpastedToken01", "EAAG\u0415pastedToken01", 'EAAG pastedToken01'].each do |pasted|
        preview(access_token: pasted)
        expect(response.parsed_body).to eq('message' => 'Invalid Credentials')
        connect(access_token: pasted)
        expect(response.parsed_body).to eq('message' => 'Invalid Credentials')
      end
      expect(a_request(:any, /./)).not_to have_been_made
    end

    it 'is for administrators of the account' do
      %w[preview connect].each do |step|
        ask(:post, "whatsapp/manual/#{step}", as: agent, **details)
        expect(response).to have_http_status(:unauthorized)
        ask(:post, "whatsapp/manual/#{step}", as: create(:user, account: create(:account), role: :administrator), **details)
        expect(response.status).to be_in([401, 404])
      end
      expect(account.inboxes.count).to eq(0)
    end
  end

  describe 'through the general inbox API' do
    def create_inbox(**config)
      ask(:post, 'inboxes', name: 'Boots', channel: { type: 'whatsapp', provider: 'whatsapp_cloud', phone_number: WhatsappConnectionStubs::PHONE,
                                                      provider_config: whatsapp_config(source: nil, **config) })
    end

    it 'connects a number with its proved secret and shows neither secret' do
      stub_whatsapp_meta
      made = perform_enqueued_jobs { create_inbox(api_key_saved: true, app_secret_owner: 'installation') }

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include(WhatsappConnectionStubs::TOKEN, WhatsappConnectionStubs::SECRET)
      expect(Inbox.find(made['id']).channel.provider_config.keys)
        .to contain_exactly('api_key', 'app_secret', 'phone_number_id', 'business_account_id', 'webhook_verify_token')
    end

    it 'refuses the same as the setup by hand, with the same codes' do
      stub_whatsapp_meta
      create_inbox(app_secret: nil)
      expect_refused('app_secret_required')
      create_inbox(app_secret: 'secret-of-another-app')
      expect_refused('app_secret_mismatch')

      stub_whatsapp_meta(in_business_app: true)
      create_inbox
      expect_refused('number_in_business_app', in_business_app)
    end

    it 'does not take the word of the request that the number is one of Embedded Signup' do
      stub_whatsapp_meta
      create_inbox(source: 'embedded_signup', app_secret: nil)
      expect_refused('app_secret_required')
      create_inbox(source: 'embedded_signup', app_secret: 'wrong-secret-of-nobody')
      expect_refused('app_secret_mismatch')

      made = perform_enqueued_jobs { create_inbox(source: 'embedded_signup') }
      expect(Inbox.find(made['id']).channel.provider_config).not_to have_key('source')
      # Embedded Signup sets the webhook itself; this number has it set as every other.
      expect(a_request(:post, %r{/#{WhatsappConnectionStubs::WABA}/subscribed_apps})).to have_been_made
    end

    it 'proves a secret given to a number of Embedded Signup too, whoever saves it' do
      stub_whatsapp_meta
      number = account.whatsapp_channels.build(phone_number: WhatsappConnectionStubs::PHONE, provider: 'whatsapp_cloud',
                                               provider_config: whatsapp_config(source: 'embedded_signup', app_secret: 'wrong-secret-of-nobody'))

      expect(number).not_to be_valid
      expect(number.errors.map(&:type)).to eq([:app_secret_mismatch])
    end

    it 'leaves 360dialog as it is' do
      stub_request(:any, %r{\Ahttps://waba\.360dialog\.io/}).to_return(status: 200, body: '{}')
      ask(:post, 'inboxes', name: 'Boots', channel: { type: 'whatsapp', provider: 'default', phone_number: WhatsappConnectionStubs::PHONE,
                                                      provider_config: { api_key: 'dialog-key' } })

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include('dialog-key')
      expect(a_request(:any, /graph\.facebook/)).not_to have_been_made
    end
  end

  describe 'a number that is connected' do
    let!(:channel) { create_connected_number(account) }
    let(:inbox) { channel.inbox }

    def save(**config)
      ask(:patch, "inboxes/#{inbox.id}", channel: { provider_config: { phone_number_id: WhatsappConnectionStubs::NUMBER, source: 'manual_setup_v2',
                                                                       business_account_id: WhatsappConnectionStubs::WABA, **config } })
    end

    it 'is not disconnected when it turns out to be in the Business app' do
      stub_whatsapp_meta(in_business_app: true)
      save(api_key: 'EAAnewTokenOfTheApp01')

      expect(response).to have_http_status(:ok)
      expect(asked_of_meta("#{WhatsappConnectionStubs::NUMBER}\\?fields=is_on_biz_app")).not_to have_been_made
    end

    it 'does not become another number that is' do
      stub_whatsapp_meta(in_business_app: true, number: '700')
      save(phone_number_id: '700')

      expect(response.parsed_body).to include('error' => 'number_in_business_app', 'message' => in_business_app)
      expect(channel.reload.provider_config['phone_number_id']).to eq(WhatsappConnectionStubs::NUMBER)

      stub_whatsapp_meta(number: '700')
      save(phone_number_id: '700')
      expect(response).to have_http_status(:ok)
      expect(channel.reload.provider_config).to include('phone_number_id' => '700', 'api_key' => WhatsappConnectionStubs::TOKEN)
    end

    it 'sets the webhook again without the messages of the Business app' do
      stub_whatsapp_meta
      ask(:post, "inboxes/#{inbox.id}/register_webhook")

      expect(response).to have_http_status(:ok)
      expect(a_request(:post, %r{/#{WhatsappConnectionStubs::WABA}/subscribed_apps})
        .with(body: { subscribed_fields: ['messages'] }.to_json)).to have_been_made
    end
  end
end
