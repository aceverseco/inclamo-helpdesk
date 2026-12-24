# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_event_stubs')

# What staff see of a message WhatsApp did not take, and what is not sent.
RSpec.describe Whatsapp::SendOnWhatsappService do
  include WhatsappEventStubs

  let(:account) { create(:account) }
  let!(:channel) { create_whatsapp_number(account: account, message_templates: templates) }
  let(:token) { channel.provider_config['api_key'] }
  let(:templates) do
    [{ 'name' => 'order_update', 'status' => 'APPROVED', 'language' => 'en_US', 'category' => 'UTILITY', 'parameter_format' => 'POSITIONAL',
       'components' => [{ 'type' => 'BODY', 'text' => 'Order {{1}}' },
                        { 'type' => 'BUTTONS', 'buttons' => [{ 'type' => 'COPY_CODE', 'text' => 'Copy' }] }] },
     { 'name' => 'waiting', 'status' => 'PENDING', 'language' => 'en_US', 'components' => [{ 'type' => 'BODY', 'text' => 'Hello' }] }]
  end
  let(:contact_inbox) { create(:contact_inbox, inbox: channel.inbox, source_id: WhatsappEventStubs::BUYER) }
  let(:conversation) do
    create(:conversation, account: account, inbox: channel.inbox, contact: contact_inbox.contact, contact_inbox: contact_inbox)
  end
  let(:sends) { a_request(:post, whatsapp_messages_address(channel)) }

  after { forget_whatsapp_locks }

  def incoming(created_at: 1.hour.ago)
    create(:message, account: account, inbox: channel.inbox, conversation: conversation, message_type: :incoming, created_at: created_at)
  end

  def outgoing(**attributes)
    create(:message, account: account, inbox: channel.inbox, conversation: conversation, message_type: :outgoing, content: 'Hello', **attributes)
  end

  def template_message(name: 'order_update', body: { '1' => '1042' }, code: 'AUTUMN')
    params = { name: name, language: 'en_US', processed_params: { body: body, buttons: [{ type: 'copy_code', parameter: code }] } }
    outgoing(additional_attributes: { template_params: params })
  end

  def deliver(message)
    SendReplyJob.perform_now(message.id)
    message.reload
  end

  def words(key, **)
    I18n.t("inclamo.whatsapp_cloud.send_errors.#{key}", **)
  end

  describe 'a refusal' do
    before { incoming }

    it "fails the message with Meta's words, and logs what Meta's support asks for" do
      error = { message: "(#131031) Locked for #{token}", code: 131_031, error_subcode: 7, fbtrace_id: 'Abc' }
      stub_whatsapp_send(channel, status: 403, body: { error: error })
      allow(Rails.logger).to receive(:error)
      message = deliver(outgoing)

      expect(message).to have_attributes(status: 'failed', external_error: '(#131031) Locked for [FILTERED]', source_id: nil)
      expect(Rails.logger).to have_received(:error)
        .with("[WHATSAPP] Message #{message.id} of channel #{channel.id} was refused: code 131031, error_subcode 7, fbtrace_id Abc " \
              '(#131031) Locked for [FILTERED]')
      expect(sends).to have_been_made.once
    end

    it 'without words names the HTTP code, whatever the answer looks like' do
      [['<html>Bad gateway</html>', 'text/html'], ['{"broken', 'application/json'], ['', 'application/json'], ['[]', 'application/json'],
       ['{"error":{"code":1}}', 'application/json'], ['{"error":"Bad gateway"}', 'application/json']].each do |body, type|
        stub_whatsapp_send(channel, status: 502, body: body, headers: { 'Content-Type' => type })
        expect(deliver(outgoing)).to have_attributes(status: 'failed', external_error: 'WhatsApp did not accept the message (HTTP 502)')
      end
    end

    it 'is written in the language of the account' do
      account.update!(locale: 'uk')
      stub_whatsapp_send(channel, status: 500, body: '')

      expect(deliver(outgoing).external_error).to eq(words('refused', code: 500, locale: :uk))
    end

    it "is not sent again by itself, and is by staff's Retry" do
      stub_whatsapp_send(channel, status: 403, body: { error: { message: 'Locked' } })
      message = deliver(outgoing)
      deliver(message)
      expect(sends).to have_been_made.once

      stub_whatsapp_send(channel)
      Messages::StatusUpdateService.new(message, 'sent').perform
      expect(deliver(message)).to have_attributes(status: 'sent', source_id: 'wamid.sent', external_error: nil)
    end
  end

  describe 'no answer' do
    before { incoming }

    it 'fails the message and does not send it again, whatever broke' do
      [Net::ReadTimeout, Net::OpenTimeout, Errno::ECONNRESET, SocketError, OpenSSL::SSL::SSLError, EOFError].each do |fault|
        WebMock.reset_executed_requests!
        stub_request(:post, whatsapp_messages_address(channel)).to_raise(fault)
        message = outgoing
        perform_enqueued_jobs(only: SendReplyJob) { SendReplyJob.perform_later(message.id) }

        expect(message.reload).to have_attributes(status: 'failed', external_error: words('no_answer'), source_id: nil)
        expect(sends).to have_been_made.once
      end
    end

    it 'is also an answer that does not say which message it is about' do
      ['<html></html>', '{}', '{"messages":[]}'].each do |body|
        stub_whatsapp_send(channel, body: body, headers: { 'Content-Type' => 'application/json' })
        expect(deliver(outgoing)).to have_attributes(status: 'failed', external_error: words('no_answer'))
      end
    end

    it 'fails a request for the phone number the same way' do
      contact_inbox.contact.update!(phone_number: nil)
      contact_inbox.update!(source_id: 'UA.2081978709342942')
      stub_request(:post, whatsapp_messages_address(channel)).to_timeout
      request = { whatsapp_contact_info: { type: 'request', state: 'pending', delivery_mode: 'interactive' } }

      expect(deliver(outgoing(content_attributes: request))).to have_attributes(status: 'failed', external_error: words('no_answer'))
    end
  end

  describe 'a template' do
    it 'that is approved and complete goes out once, after the 24 hours too' do
      incoming(created_at: 25.hours.ago)
      stub_whatsapp_send(channel)

      expect(deliver(template_message)).to have_attributes(status: 'sent', source_id: 'wamid.sent')
      values = ['"text":"1042"', '"coupon_code":"AUTUMN"']
      expect(sends.with { |request| values.all? { |value| request.body.include?(value) } }).to have_been_made.once
    end

    it 'that would be refused does not go out, and says why' do
      {
        template_message(name: 'waiting') => words('template_not_approved', name: 'waiting', status: 'PENDING'),
        template_message(name: 'invented') => words('template_missing', name: 'invented', language: 'en_US'),
        template_message(body: { '1' => '' }) =>
          words('template_value_missing', name: 'order_update', place: words('places.body', variable: '{{1}}')),
        template_message(code: '') => words('template_value_missing', name: 'order_update', place: words('places.button', button: 'Copy')),
        template_message(code: 'LONGER THAN FIFTEEN') =>
          words('template_bad_value', name: 'order_update', reason: 'Coupon code cannot exceed 15 characters')
      }.each { |message, reason| expect(deliver(message)).to have_attributes(status: 'failed', external_error: reason) }
      expect(sends).not_to have_been_made
    end

    it "of another inbox is not this inbox's" do
      create_whatsapp_number(account: account, phone_number: '+380440000002', phone_number_id: 'number-2',
                             message_templates: [templates.first.merge('name' => 'theirs')])

      expect(deliver(template_message(name: 'theirs')).external_error).to eq(words('template_missing', name: 'theirs', language: 'en_US'))
    end

    it 'goes out on Retry once the list says it is approved' do
      message = deliver(template_message(name: 'waiting'))
      channel.update_columns(message_templates: [templates.last.merge('status' => 'APPROVED')]) # rubocop:disable Rails/SkipsModelValidations
      stub_whatsapp_send(channel)
      Messages::StatusUpdateService.new(message, 'sent').perform

      expect(deliver(Message.find(message.id))).to have_attributes(status: 'sent', source_id: 'wamid.sent')
    end
  end

  describe 'the satisfaction survey' do
    let(:survey) { conversation.messages.find_by!(content_type: :input_csat) }

    before do
      listed = [{ id: '1', name: 'survey', status: 'APPROVED', language: 'en' }]
      channel.inbox.update!(csat_survey_enabled: true, csat_config: { 'template' => { 'name' => 'survey', 'language' => 'en' } })
      stub_request(:get, %r{/message_templates})
        .to_return(status: 200, headers: WhatsappEventStubs::JSON_HEADERS, body: { data: listed }.to_json)
    end

    def close_and_ask
      conversation.update!(status: :resolved)
      perform_enqueued_jobs(only: SendReplyJob) { CsatSurveyService.new(conversation: Conversation.find(conversation.id)).perform }
    end

    it "keeps Meta's reason, outside the 24 hours and inside them, and is not sent as a text" do
      [25.hours.ago, 1.hour.ago].each do |written|
        WebMock.reset_executed_requests!
        stub_whatsapp_send(channel, status: 403, body: { error: { message: '(#131031) Locked' } })
        incoming(created_at: written)
        close_and_ask

        expect(survey).to have_attributes(status: 'failed', external_error: '(#131031) Locked')
        expect(sends).to have_been_made.once
        conversation.messages.destroy_all
      end
    end

    it 'without an answer says so instead of disappearing' do
      stub_request(:post, whatsapp_messages_address(channel)).to_timeout
      close_and_ask

      expect(survey).to have_attributes(status: 'failed', external_error: words('no_answer'))
    end
  end

  it 'puts no secret into the log of a file that could not be handed over' do
    incoming
    message = outgoing
    attachment = message.attachments.new(account: account, file_type: :image)
    attachment.file.attach(io: Rails.root.join('spec/assets/avatar.png').open, filename: 'photo.png', content_type: 'image/png')
    attachment.save!
    stub_request(:post, %r{/media\z})
      .to_return(status: 400, headers: WhatsappEventStubs::JSON_HEADERS, body: { error: { message: "Bad #{token}" } }.to_json)
    allow(Rails.logger).to receive(:warn)
    Whatsapp::MediaUploadService.new(channel, attachment).perform

    expect(Rails.logger).to have_received(:warn).with(/Media upload failed.*HTTP 400 Bad \[FILTERED\]/)
  end

  describe 'a campaign' do
    around { |example| with_modified_env(INCLAMO_WHATSAPP_CAMPAIGN_ACCOUNTS: '*') { example.run } }

    let(:label) { create(:label, account: account) }

    def run_campaign(name, body: { '1' => '1042' })
      create(:contact, :with_phone_number, account: account).update_labels([label.title])
      values = { 'body' => body, 'buttons' => [{ 'type' => 'copy_code', 'parameter' => 'A' }] }
      params = { 'name' => name, 'language' => 'en_US', 'processed_params' => values }
      campaign = create(:campaign, account: account, inbox: channel.inbox, audience: [{ type: 'Label', id: label.id }], template_params: params)
      Whatsapp::OneoffCampaignService.new(campaign: campaign).perform_batch(0)
    end

    it 'passes the same check' do
      stub_whatsapp_send(channel)
      run_campaign('waiting')
      run_campaign('order_update', body: { '1' => '' })
      expect(sends).not_to have_been_made

      run_campaign('order_update')
      expect(sends).to have_been_made.at_least_once
    end

    it 'goes on after a recipient without an answer' do
      stub_request(:post, whatsapp_messages_address(channel)).to_timeout

      expect { run_campaign('order_update') }.not_to raise_error
    end
  end
end
