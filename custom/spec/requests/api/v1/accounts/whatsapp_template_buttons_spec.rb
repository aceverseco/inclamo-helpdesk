# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_event_stubs')

# A template's button is named to Meta by its place among all the buttons. The
# dashboard puts a value at that place and null at the others, and Rails takes
# every null out of a list it receives.
RSpec.describe 'The buttons of a WhatsApp template', type: :request do
  include WhatsappEventStubs

  let(:account) { create(:account) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:buttons) do
    [{ 'type' => 'QUICK_REPLY', 'text' => 'Thanks' }, { 'type' => 'URL', 'text' => 'Track', 'url' => 'https://a.example/{{1}}' },
     { 'type' => 'URL', 'text' => 'Site', 'url' => 'https://a.example' }, { 'type' => 'COPY_CODE', 'text' => 'Copy' }]
  end
  let(:templates) do
    [{ 'name' => 'order_update', 'status' => 'APPROVED', 'language' => 'en_US', 'category' => 'UTILITY', 'parameter_format' => 'POSITIONAL',
       'components' => [{ 'type' => 'BODY', 'text' => 'Hello' }, { 'type' => 'BUTTONS', 'buttons' => buttons }] }]
  end
  let!(:channel) { create_whatsapp_number(account: account, message_templates: templates) }
  let(:conversation) do
    contact_inbox = create(:contact_inbox, inbox: channel.inbox, source_id: WhatsappEventStubs::BUYER)
    create(:conversation, account: account, inbox: channel.inbox, contact: contact_inbox.contact, contact_inbox: contact_inbox)
  end
  # As the dashboard writes them: { type, parameter } at the place of its button.
  let(:filled) { [nil, { type: 'url', parameter: '1042' }, nil, { type: 'copy_code', parameter: 'AUTUMN' }] }

  def params(values)
    { name: 'order_update', language: 'en_US', processed_params: { buttons: values } }
  end

  def ask(path, **body)
    post "/api/v1/accounts/#{account.id}/#{path}", params: body, headers: administrator.create_new_auth_token, as: :json
    expect(response).to have_http_status(:ok)
    response.parsed_body
  end

  def send_message(values)
    made = perform_enqueued_jobs(only: SendReplyJob) do
      ask("conversations/#{conversation.display_id}/messages", content: 'Hello', template_params: params(values))
    end
    Message.find(made['id'])
  end

  # The place and the value of each button in what Meta was sent.
  def expect_sent(*places)
    expect(a_request(:post, whatsapp_messages_address(channel)).with do |request|
      sent = JSON.parse(request.body).dig('template', 'components').map { |one| [one['sub_type'], one['index'], one['parameters'].first.values.last] }
      sent == places
    end).to have_been_made.once
  end

  it 'are sent with their values at their own places' do
    stub_whatsapp_send(channel)

    expect(send_message(filled)).to have_attributes(status: 'sent', source_id: 'wamid.sent', external_error: nil)
    expect_sent(['url', 1, '1042'], ['copy_code', 3, 'AUTUMN'])
  end

  it "are sent the same way on staff's Retry, from the message as it was stored" do
    stub_whatsapp_send(channel, status: 500, body: '')
    message = send_message(filled)
    expect(message).to have_attributes(status: 'failed')
    expect(message.additional_attributes['template_params']['processed_params']['buttons'].size).to eq(2)

    WebMock.reset_executed_requests!
    stub_whatsapp_send(channel)
    perform_enqueued_jobs(only: SendReplyJob) { ask("conversations/#{conversation.display_id}/messages/#{message.id}/retry") }
    expect_sent(['url', 1, '1042'], ['copy_code', 3, 'AUTUMN'])
  end

  it 'are sent by a campaign at their own places' do
    account.enable_features!(:campaigns)
    stub_whatsapp_send(channel)
    label = create(:label, account: account)
    create(:contact, :with_phone_number, account: account).update_labels([label.title])
    made = with_modified_env(INCLAMO_WHATSAPP_CAMPAIGN_ACCOUNTS: '*') do
      ask('campaigns', campaign: { title: 'Autumn', message: 'Hello', inbox_id: channel.inbox.id, scheduled_at: 1.day.from_now,
                                   audience: [{ type: 'Label', id: label.id }], template_params: params(filled) })
    end
    Whatsapp::OneoffCampaignService.new(campaign: account.campaigns.find_by!(display_id: made['id'])).perform_batch(0)

    expect_sent(['url', 1, '1042'], ['copy_code', 3, 'AUTUMN'])
  end

  it 'name the one that was left empty' do
    empty = [nil, { type: 'url', parameter: '1042' }, nil, { type: 'copy_code', parameter: '' }]
    place = I18n.t('inclamo.whatsapp_cloud.send_errors.places.button', button: 'Copy')

    expect(send_message(empty)).to have_attributes(
      status: 'failed', external_error: I18n.t('inclamo.whatsapp_cloud.send_errors.template_value_missing', name: 'order_update', place: place)
    )
    expect(a_request(:post, whatsapp_messages_address(channel))).not_to have_been_made
  end
end
