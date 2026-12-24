# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_connection_stubs')

# Meta's Embedded Signup is offered to the accounts the operator names, to
# nobody by default, and to administrators only.
RSpec.describe 'Embedded Signup of WhatsApp', type: :request do
  let(:account) { create(:account) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:signup) { { code: 'code', business_id: '1', waba_id: WhatsappConnectionStubs::WABA, phone_number_id: WhatsappConnectionStubs::NUMBER } }

  before do
    use_installation_secrets(whatsapp: 'whatsapp-app')
    stub_whatsapp_meta(secrets: ['whatsapp-app'], refusals: { 'oauth/access_token' => [200, { access_token: WhatsappConnectionStubs::TOKEN }] })
  end

  def offering(accounts, &)
    with_modified_env(INCLAMO_WHATSAPP_EMBEDDED_SIGNUP_ACCOUNTS: accounts, &)
  end

  def sign_up(as: administrator, to: account, **params)
    post "/api/v1/accounts/#{to.id}/whatsapp/authorization", params: { **signup, **params }, headers: as.create_new_auth_token, as: :json
    response.parsed_body
  end

  it 'is refused to everybody by default, for a new inbox and for one that exists, and Meta is not asked' do
    inbox = create_connected_number(account).inbox
    [nil, '', ' ', '0', "1#{account.id}"].each do |accounts|
      offering(accounts) do
        [administrator, agent].product([{}, { inbox_id: inbox.id }]).each do |person, params|
          sign_up(as: person, **params)
          expect(response).to have_http_status(:unauthorized)
        end
      end
    end
    expect(a_request(:any, /./)).not_to have_been_made
  end

  it 'is for the administrators of an account on the list' do
    offering("0, #{account.id}") do
      sign_up(as: agent)
      expect(response).to have_http_status(:unauthorized)
      sign_up(as: create(:user, account: create(:account), role: :administrator))
      expect(response.status).to be_in([401, 404])

      made = sign_up
      expect(response).to have_http_status(:ok)
      expect(Inbox.find(made['id']).channel.provider_config).to include('source' => 'embedded_signup', 'api_key' => WhatsappConnectionStubs::TOKEN)
    end
  end

  it "gives a number connected by hand the access of Meta's own window, whatever secret it had before" do
    channel = create_connected_number(account, api_key: 'EAAtokenOfTheirOwnApp01')
    offering(account.id.to_s) { sign_up(inbox_id: channel.inbox.id) }

    expect(response).to have_http_status(:ok)
    expect(channel.reload.provider_config).to include('source' => 'embedded_signup', 'api_key' => WhatsappConnectionStubs::TOKEN,
                                                      'app_secret' => WhatsappConnectionStubs::SECRET)
  end

  it 'connects no number of the WhatsApp Business app, whether the page or Meta says so' do
    sentence = 'This number is used in the WhatsApp Business app. Use another number.'
    offering('*') do
      expect(sign_up(is_coexistence: true)).to eq('success' => false, 'error' => sentence)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(a_request(:any, /./)).not_to have_been_made

      stub_whatsapp_meta(in_business_app: true, refusals: { 'oauth/access_token' => [200, { access_token: WhatsappConnectionStubs::TOKEN }] })
      expect(sign_up(is_coexistence: false)).to eq('success' => false, 'error' => sentence)
    end
    expect(account.whatsapp_channels.count + account.inboxes.count).to eq(0)
  end

  describe 'the page of the dashboard' do
    # What the page hands to the interface of an account.
    def shown_at(path)
      controller = DashboardController.new
      controller.set_request!(ActionDispatch::Request.new(Rack::MockRequest.env_for(path)))
      controller.send(:set_global_config)
      controller.instance_variable_get(:@global_config).values_at('WHATSAPP_APP_ID', 'WHATSAPP_CONFIGURATION_ID')
    end

    before do
      allow(GlobalConfigService).to receive(:load).with('WHATSAPP_APP_ID', '').and_return('4711')
      allow(GlobalConfigService).to receive(:load).with('WHATSAPP_CONFIGURATION_ID', '').and_return('4712')
    end

    it 'names the Meta app only on pages of an account on the list' do
      expect(shown_at("/app/accounts/#{account.id}/settings/inboxes/new")).to eq(['', ''])

      offering(account.id.to_s) do
        expect(shown_at("/app/accounts/#{account.id}")).to eq(%w[4711 4712])
        expect(shown_at("/app/accounts/#{account.id}/settings/inboxes/new")).to eq(%w[4711 4712])
        ["/app/accounts/#{account.id}1/settings", '/app/login', '/app', "/app/login?next=/app/accounts/#{account.id}"].each do |path|
          expect(shown_at(path)).to eq(['', ''])
        end
      end
      offering('*') { expect(shown_at('/app/accounts/1/dashboard')).to eq(%w[4711 4712]) }
    end
  end
end
