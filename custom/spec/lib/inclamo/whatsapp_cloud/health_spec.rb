# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_connection_stubs')

# Whether a number can send, as Meta says it, beside the health Chatwoot reads.
RSpec.describe Inclamo::WhatsappCloud::Health, type: :request do
  let(:account) { create(:account) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let!(:channel) { create_connected_number(account) }
  let(:field) { "#{WhatsappConnectionStubs::NUMBER}?health_status" }
  let(:blocked) do
    { can_send_message: 'BLOCKED',
      entities: [
        { entity_type: 'PHONE_NUMBER', id: WhatsappConnectionStubs::NUMBER, can_send_message: 'AVAILABLE' },
        { entity_type: 'WABA', id: WhatsappConnectionStubs::WABA, can_send_message: 'BLOCKED',
          errors: [{ error_code: 141_006, error_description: "Payment method error #{WhatsappConnectionStubs::TOKEN}",
                     possible_solution: 'Add a payment method.' }] },
        { entity_type: 'BUSINESS', id: '1', can_send_message: 'LIMITED', additional_info: ['The business is not verified.'] },
        { entity_type: 'APP', id: '2', can_send_message: 'AVAILABLE' }
      ] }
  end

  def health(status: nil, refusals: {}, in_business_app: false)
    stub_whatsapp_meta(refusals: { field => [200, { id: '1', health_status: status }.compact], **refusals }, in_business_app: in_business_app)
    get "/api/v1/accounts/#{account.id}/inboxes/#{channel.inbox.id}/health", headers: administrator.create_new_auth_token
    response.parsed_body
  end

  it "adds Meta's answer about the number, its account, the business and the app, under Meta's names" do
    shown = health(status: blocked)

    expect(response).to have_http_status(:ok)
    expect(shown).to include('status' => 'CONNECTED', 'business_account_name' => 'Example Boots')
    expect(shown['health_status']['can_send_message']).to eq('BLOCKED')
    nothing = { 'errors' => [], 'additional_info' => [] }
    expect(shown['health_status']['entities']).to eq(
      [
        { **nothing, 'entity_type' => 'PHONE_NUMBER', 'id' => WhatsappConnectionStubs::NUMBER, 'can_send_message' => 'AVAILABLE' },
        { **nothing, 'entity_type' => 'WABA', 'id' => WhatsappConnectionStubs::WABA, 'can_send_message' => 'BLOCKED',
                     'errors' => [{ 'error_code' => 141_006, 'error_description' => 'Payment method error [FILTERED]',
                                    'possible_solution' => 'Add a payment method.' }] },
        { **nothing, 'entity_type' => 'BUSINESS', 'id' => '1', 'can_send_message' => 'LIMITED',
                     'additional_info' => ['The business is not verified.'] },
        { **nothing, 'entity_type' => 'APP', 'id' => '2', 'can_send_message' => 'AVAILABLE' }
      ]
    )
  end

  it 'leaves the page as it was when Meta refuses the field, does not answer or answers something else' do
    [{ refusals: { field => [400, { error: { message: 'nonexisting field', code: 100 } }] } }, { refusals: { field => [500, ''] } },
     { refusals: { field => [200, 'no JSON'] } }, { status: 'BLOCKED' }, { status: {} }, {}].each do |answer|
      shown = health(**answer)

      expect(response).to have_http_status(:ok)
      expect(shown).to include('status' => 'CONNECTED', 'health_status' => nil)
    end
  end

  it 'says that the number is in the WhatsApp Business app' do
    expect(health(in_business_app: true)).to include('is_on_biz_app' => true)
  end

  it "keeps nothing secret of Meta's refusal: not in the answer, the log or the inbox" do
    written = StringIO.new
    allow(Rails).to receive(:logger).and_return(ActiveSupport::Logger.new(written))
    refusal = { error: { message: "Error validating access token #{WhatsappConnectionStubs::TOKEN}", code: 190, error_subcode: 463 } }
    shown = health(refusals: { WhatsappConnectionStubs::NUMBER => [401, refusal] })

    expect(shown['error']).to eq('type' => 'authorization', 'message' => 'Error validating access token [FILTERED]', 'http_status' => 401,
                                 'code' => 190, 'subcode' => 463)
    expect(channel.reload.phone_number_health_error).to eq('Error validating access token [FILTERED]')
    expect(written.string).not_to include(WhatsappConnectionStubs::TOKEN)
  end

  it 'keeps nothing secret of a refused business profile in the log, and shows the rest' do
    written = StringIO.new
    allow(Rails).to receive(:logger).and_return(ActiveSupport::Logger.new(written))
    refusal = { error: { message: "Malformed access token #{WhatsappConnectionStubs::TOKEN}", code: 190 } }
    shown = health(refusals: { "#{WhatsappConnectionStubs::NUMBER}/whatsapp_business_profile" => [401, refusal] })

    expect(shown).to include('status' => 'CONNECTED')
    expect(written.string).to include('Business profile unavailable: http_status=401 code=190 subcode= message=Malformed access token [FILTERED]')
    expect(written.string).not_to include(WhatsappConnectionStubs::TOKEN)
  end

  it 'is not read by the periodic check, which shows it to nobody' do
    stub_whatsapp_meta
    Channels::Whatsapp::HealthSyncJob.perform_now(channel)

    expect(channel.reload.phone_number_health).to include('status' => 'CONNECTED')
    expect(channel.phone_number_health).not_to have_key('health_status')
    expect(a_request(:get, /fields=health_status/)).not_to have_been_made
  end
end
