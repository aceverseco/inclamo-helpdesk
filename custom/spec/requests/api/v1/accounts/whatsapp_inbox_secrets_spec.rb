# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_connection_stubs')

# The secrets of a WhatsApp number go in and never come out.
RSpec.describe 'Secrets of a WhatsApp inbox', type: :request do
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let!(:channel) { create_connected_number(account) }
  let(:inbox) { channel.inbox }
  let(:base) { "/api/v1/accounts/#{account.id}" }
  let(:secrets) { WhatsappConnectionStubs::EVERY_SECRET }

  before do
    use_installation_secrets
    stub_whatsapp_meta
  end

  def ask(verb, path, as: administrator, headers: as.create_new_auth_token, **params)
    public_send(verb, "#{base}/#{path}", params: params, headers: headers, as: (:json unless verb == :get))
    response.parsed_body
  end

  def expect_no_secret(status: 200)
    expect(response.status).to eq(status), response.body
    secrets.each { |secret| expect(response.body).not_to include(secret) }
    expect(response.body).not_to match(/"(?:api_key|app_secret|app_secret_key|client_secret|api_secret|verification_pin|app_secret_owner)"/)
  end

  describe 'everything that shows an inbox' do
    around { |example| with_modified_env(INCLAMO_WHATSAPP_CAMPAIGN_ACCOUNTS: '*') { example.run } }

    # The templates that render Chatwoot's inbox partial. A new one, after an
    # update of Chatwoot, has to be asked below or named here with a reason.
    asked = %w[_campaign accounts/inboxes/index accounts/inboxes/show accounts/inboxes/create accounts/inboxes/update
               accounts/assignment_policies/inboxes/index]
    never_a_whatsapp_number = %w[accounts/callbacks/reauthorize_page accounts/portals/_portal accounts/inboxes/reset_secret
                                 accounts/channels/twilio_channels/create]
    without_a_route = %w[accounts/whatsapp/callbacks/embedded_signup]

    it 'is known' do
      roots = [Rails.root.join('app/views/api/v1'), Rails.root.join('custom/app/views/api/v1')]
      rendering = roots.flat_map { |root| root.glob('**/*.jbuilder').select { |file| file.read.include?("'api/v1/models/inbox'") } }
      names = rendering.map { |file| file.to_s[%r{/api/v1/(?:models/)?(.*)\.json\.jbuilder}, 1] }

      expect(names).to match_array(asked + never_a_whatsapp_number + without_a_route)
      templates = Rails.root.glob('{app,custom/app}/views/**/*').select { |file| file.file? && file.read.include?('provider_config') }
      expect(templates.map { |file| file.relative_path_from(Rails.root).to_s })
        .to contain_exactly('app/views/api/v1/models/_inbox.json.jbuilder', 'custom/app/views/api/v1/models/_inbox.json.jbuilder')
    end

    it 'holds no secret, and says which are saved' do
      policy = create(:assignment_policy, account: account)
      create(:inbox_assignment_policy, inbox: inbox, assignment_policy: policy)
      campaign = create(:campaign, account: account, inbox: inbox, audience: [], template_params: { name: 'x' }, scheduled_at: 1.day.from_now)

      shown = ask(:get, "inboxes/#{inbox.id}")
      expect_no_secret
      expect(shown['provider_config']).to eq(
        'phone_number_id' => WhatsappConnectionStubs::NUMBER, 'business_account_id' => WhatsappConnectionStubs::WABA,
        'source' => 'manual_setup_v2', 'webhook_verify_token' => 'verify-token', 'api_key_saved' => true, 'app_secret_saved' => true
      )
      expect(shown['callback_webhook_url']).to end_with("/webhooks/whatsapp/#{WhatsappConnectionStubs::PHONE}")

      ['inboxes', 'campaigns', "campaigns/#{campaign.display_id}", "assignment_policies/#{policy.id}/inboxes", "inboxes/#{inbox.id}/health",
       "inboxes/#{inbox.id}/message_templates", "whatsapp/manual/#{inbox.id}/webhook_status"].each do |path|
        ask(:get, path)
        expect_no_secret
      end
      ask(:patch, "inboxes/#{inbox.id}", name: 'Orders')
      expect_no_secret
      ask(:patch, "campaigns/#{campaign.display_id}", title: 'Autumn')
      expect_no_secret
    end

    it 'holds none for an agent, or for a personal API token of an administrator' do
      create(:inbox_member, inbox: inbox, user: agent)
      expect(ask(:get, "inboxes/#{inbox.id}", as: agent)).not_to have_key('provider_config')
      expect_no_secret

      ask(:get, "inboxes/#{inbox.id}", headers: { api_access_token: administrator.access_token.token })
      expect_no_secret
    end

    it 'holds none in what webhooks and the live connection are sent' do
      conversation = create(:conversation, account: account, inbox: inbox)
      [inbox.webhook_data, Inbox::EventDataPresenter.new(inbox).push_data, conversation.webhook_data, conversation.push_event_data,
       inbox.as_json, channel.as_json].each do |sent|
        secrets.each { |secret| expect(sent.to_json).not_to include(secret) }
      end
    end

    it 'says what is not saved' do
      channel.update_columns(provider_config: channel.provider_config.except('app_secret', 'api_key')) # rubocop:disable Rails/SkipsModelValidations

      expect(ask(:get, "inboxes/#{inbox.id}")['provider_config']).to include('api_key_saved' => false, 'app_secret_saved' => false)
    end
  end

  describe 'saving' do
    # As the dashboard does it: what it was shown, and what was typed.
    def save(as: administrator, **typed)
      shown = ask(:get, "inboxes/#{inbox.id}")['provider_config']
      ask(:patch, "inboxes/#{inbox.id}", as: as, channel: { provider_config: shown.merge(typed.stringify_keys).compact })
    end

    def stored
      Channel::Whatsapp.find(channel.id).provider_config
    end

    it 'keeps the secrets an update does not bring, or brings empty' do
      before = stored
      save
      expect_no_secret
      save(api_key: '', app_secret: ' ', verification_pin: '')
      expect_no_secret

      expect(stored).to eq(before)
      expect(stored.keys).not_to include('api_key_saved', 'app_secret_saved')
    end

    it 'replaces the token and the secret of the app, together too' do
      save(api_key: ' EAAnewTokenOfTheApp01 ')
      expect_no_secret
      expect(stored).to include('api_key' => 'EAAnewTokenOfTheApp01', 'app_secret' => WhatsappConnectionStubs::SECRET)

      stub_whatsapp_meta(secrets: ['secret-of-the-next-app'])
      save(api_key: 'EAAtokenOfTheNextApp01', app_secret: 'secret-of-the-next-app')
      expect_no_secret
      expect(response.body).not_to include('secret-of-the-next-app')
      expect(stored).to include('api_key' => 'EAAtokenOfTheNextApp01', 'app_secret' => 'secret-of-the-next-app',
                                'verification_pin' => WhatsappConnectionStubs::PIN)
    end

    it 'keeps no old secret of the app under another name' do
      old = whatsapp_config(app_secret: nil, client_secret: 'old-secret')
      channel.update_columns(provider_config: old) # rubocop:disable Rails/SkipsModelValidations
      save(app_secret: WhatsappConnectionStubs::SECRET)

      expect(response).to have_http_status(:ok)
      expect(stored['client_secret']).to be_nil
      expect(stored['app_secret']).to eq(WhatsappConnectionStubs::SECRET)
    end

    it 'refuses a secret of another app and a token of another app, and changes nothing' do
      before = stored
      expect(save(app_secret: 'secret-of-another-app')).to include('error' => 'app_secret_mismatch', 'message' => /does not belong/)
      expect_no_secret(status: 422)
      expect(response.body).not_to include('secret-of-another-app')

      stub_whatsapp_meta(secrets: ['secret-of-another-app'])
      expect(save(api_key: 'EAAtokenOfAnotherApp01')).to include('error' => 'app_secret_mismatch')
      expect(stored).to eq(before)
    end

    it 'lets a number without a known secret get a new token, and still calls the secret missing' do
      channel.update_columns(provider_config: whatsapp_config(app_secret: nil)) # rubocop:disable Rails/SkipsModelValidations
      shown = save(api_key: 'EAAnewTokenOfTheApp01')

      expect(response).to have_http_status(:ok)
      expect(shown['provider_config']).to include('api_key_saved' => true, 'app_secret_saved' => false)
    end

    it 'does not take the word of the dashboard for whose secret signs' do
      channel.update_columns(provider_config: whatsapp_config(app_secret: nil)) # rubocop:disable Rails/SkipsModelValidations
      shown = save(app_secret_owner: 'installation', app_secret_saved: true)

      expect(shown['provider_config']['app_secret_saved']).to be(false)
      expect(stored).not_to have_key('app_secret_owner')
    end

    # The installation's encryption keys were changed, or its database was
    # restored beside new ones.
    it 'puts right a number whose secrets cannot be decrypted, and the other inboxes are shown meanwhile' do
      seal_with_other_keys(channel, 'api_key', 'app_secret', 'verification_pin')
      shown = ask(:get, 'inboxes')['payload'].find { |one| one['id'] == inbox.id }
      expect(response).to have_http_status(:ok)
      expect(shown['provider_config']).to include('phone_number_id' => WhatsappConnectionStubs::NUMBER, 'api_key_saved' => false,
                                                  'app_secret_saved' => false)
      post "/webhooks/whatsapp/#{channel.phone_number}", params: '{}', headers: { 'CONTENT_TYPE' => 'application/json' }
      expect(response).to have_http_status(:unauthorized)

      save(api_key: WhatsappConnectionStubs::TOKEN, app_secret: WhatsappConnectionStubs::SECRET)
      expect_no_secret
      expect(stored).to include('api_key' => WhatsappConnectionStubs::TOKEN, 'app_secret' => WhatsappConnectionStubs::SECRET)
    end

    it 'takes a new token when only the token cannot be decrypted, and keeps the secret of the app' do
      seal_with_other_keys(channel, 'api_key')
      save(api_key: 'EAAnewTokenOfTheApp01')

      expect(response).to have_http_status(:ok)
      expect(stored).to include('api_key' => 'EAAnewTokenOfTheApp01', 'app_secret' => WhatsappConnectionStubs::SECRET,
                                'verification_pin' => WhatsappConnectionStubs::PIN)
    end

    it 'does not touch the secrets when the name of the inbox changes' do
      expect { ask(:patch, "inboxes/#{inbox.id}", name: 'Orders') }.not_to(change { stored_config(channel) })
      expect(inbox.reload.name).to eq('Orders')
    end

    # Only Meta's window, through its own route, connects a number so.
    it 'does not take the word of the request that a number is one of Embedded Signup' do
      save(source: 'embedded_signup')
      expect(response).to have_http_status(:ok)
      expect(stored['source']).to eq('manual_setup_v2')

      save(source: 'embedded_signup', app_secret: 'secret-of-another-app')
      expect(response.parsed_body).to include('error' => 'app_secret_mismatch')
      expect(stored['app_secret']).to eq(WhatsappConnectionStubs::SECRET)
    end

    describe 'a number of Embedded Signup' do
      before do
        use_installation_secrets(whatsapp: 'whatsapp-app')
        stub_whatsapp_meta(secrets: ['whatsapp-app'])
        config = channel.provider_config.except('app_secret').merge('source' => 'embedded_signup')
        channel.update_columns(provider_config: config) # rubocop:disable Rails/SkipsModelValidations
      end

      it 'stays one while its access is not changed' do
        shown = save(calling_enabled: true)

        expect(response).to have_http_status(:ok)
        expect(stored).to include('source' => 'embedded_signup', 'calling_enabled' => true)
        expect(shown['provider_config']['app_secret_saved']).to be(true)
      end

      it 'is one no more with a token or a secret entered by hand, which are proved as any other' do
        stub_whatsapp_meta(secrets: [WhatsappConnectionStubs::SECRET])
        expect(save(api_key: 'EAAtokenOfAnotherApp01')).to include('error' => 'app_secret_required')
        expect(save(app_secret: 'wrong-secret-of-nobody')).to include('error' => 'app_secret_mismatch')
        expect(stored).to include('source' => 'embedded_signup', 'api_key' => WhatsappConnectionStubs::TOKEN)

        save(api_key: 'EAAtokenOfAnotherApp01', app_secret: WhatsappConnectionStubs::SECRET)
        expect(response).to have_http_status(:ok)
        expect(stored).to include('api_key' => 'EAAtokenOfAnotherApp01', 'app_secret' => WhatsappConnectionStubs::SECRET)
        expect(stored['source']).to be_nil
      end

      it "leaves nothing secret of Meta's refusal in the log when it is given an access of its own" do
        written = StringIO.new
        allow(Rails).to receive(:logger).and_return(ActiveSupport::Logger.new(written))
        refusal = { error: { message: 'Malformed access token EAAtokenOfAnotherApp01', code: 190 } }
        stub_whatsapp_meta(refusals: { "#{WhatsappConnectionStubs::WABA}/message_templates" => [401, refusal] })
        save(source: nil, api_key: 'EAAtokenOfAnotherApp01')

        expect(response).to have_http_status(:unprocessable_entity)
        expect(written.string).to include('check=waba_or_token_check http_status=401 meta_error=Malformed access token [FILTERED]')
        expect(written.string).not_to include('EAAtokenOfAnotherApp01')
      end
    end

    it "says 'Invalid Credentials' of an id no address can hold" do
      expect(save(business_account_id: '100200 300')['message']).to include('Invalid Credentials')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(stored['business_account_id']).to eq(WhatsappConnectionStubs::WABA)
    end

    it 'is for administrators of the account' do
      create(:inbox_member, inbox: inbox, user: agent)
      ask(:patch, "inboxes/#{inbox.id}", as: agent, channel: { provider_config: { app_secret: 'x' } })
      expect(response).to have_http_status(:unauthorized)

      stranger = create(:user, account: create(:account), role: :administrator)
      ask(:patch, "inboxes/#{inbox.id}", as: stranger, channel: { provider_config: { app_secret: 'x' } })
      expect(response.status).to be_in([401, 404])
      expect(stored['app_secret']).to eq(WhatsappConnectionStubs::SECRET)
    end

    it "says 'Invalid Credentials' of a token with a character no address can hold, and lets it into no text" do
      written = StringIO.new
      allow(Rails).to receive(:logger).and_return(ActiveSupport::Logger.new(written))
      ["EAAG\u200BpastedToken01", "EAAG\u0415pastedToken01", 'EAAG pastedToken01', "EAAG\npastedToken01"].each do |pasted|
        expect(save(api_key: pasted)['message']).to include('Invalid Credentials')
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.body + written.string).not_to include('pastedToken01')
      end
      expect(stored['api_key']).to eq(WhatsappConnectionStubs::TOKEN)
    end
  end

  it 'keeps every secret out of the request log' do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    config = { api_key: 'c', app_secret: 'd', verification_pin: 1, phone_number_id: '2' }
    hidden = config.keys.index_with('[FILTERED]').merge(phone_number_id: '2')

    expect(filter.filter(access_token: 'a', app_secret: 'b', channel: { provider_config: config }))
      .to eq(access_token: '[FILTERED]', app_secret: '[FILTERED]', channel: { provider_config: hidden })
  end
end
