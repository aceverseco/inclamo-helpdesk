# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

RSpec.describe 'Inclamo AI agent: the Slack message of a filed call', type: :request do
  include AiServiceStubs

  let(:account) { create(:account) }
  let(:website) { create(:channel_widget, account: account).inbox }
  let!(:record) { connect_ai_agent(account, [website]) }
  let(:bot) { AgentBot.find(record.agent_bot_id) }
  let(:bot_headers) { { 'api_access_token' => bot.access_token.token } }
  let(:path) { "/api/v1/accounts/#{account.id}/inclamo/calls" }
  let(:channel) { 'C0SUPPORT' }
  let(:slack_url) { 'https://slack.com/api/chat.postMessage' }
  # The bodies Slack received, one per message.
  let(:posted) { [] }
  let(:slack_answer) { { ok: true, channel: 'C0SUPPORT', ts: '1765600000.000100' } }

  let(:turns) do
    [
      { role: 'agent', text: "Hello, you have reached the shop's assistant." },
      { role: 'caller', text: 'Hi, call me back on 050 123 45 67, my order lacks a part.' },
      { role: 'agent', text: 'I will pass it to the team right away.' }
    ]
  end

  # As a connection leaves the account: with the AI service's fixed labels.
  before do
    Inclamo::Ai::Labels.ensure_fixed!(account)
    stub_request(:any, /ai\.example\.com/)
    stub_request(:post, slack_url).to_return do |request|
      json = request.headers['Content-Type'].to_s.include?('json')
      posted << (json ? JSON.parse(request.body) : Rack::Utils.parse_query(request.body)).transform_values(&:to_s)
      { status: 200, body: slack_answer.to_json, headers: { 'Content-Type' => 'application/json' } }
    end
  end

  def call(overrides = {})
    {
      call_id: 'c-17', entry: 'inbound', line: '+15550100100',
      caller: { phone: '+15550100001', name: 'Anna' },
      ended_at: '2026-11-07T14:03:12Z', duration: 192, outcome: 'request', needs_team: true,
      labels: %w[inclamo_call inclamo_inbound inclamo_handover],
      recording_url: 'https://ai.example.com/calls/c-17',
      turns: turns,
      record: "Request for the team · Inbound call · +1 555 010 0001 · 3 min 12 s\n\n" \
              'Summary: a part is missing from order 1042. Call back on +15550100001 or (555) 010-0001, ' \
              "or write to anna@example.com.\n\n" \
              'Call card (transcript and recording): https://builder.example.com/?call=c-17'
    }.merge(overrides)
  end

  def file(**overrides)
    perform_enqueued_jobs { post path, params: call(overrides), headers: bot_headers, as: :json }
  end

  def slack_on(**attributes)
    create(:integrations_hook, { account: account, reference_id: channel }.merge(attributes))
  end

  def turned_on_for(*accounts, &block)
    with_modified_env({ INCLAMO_CALL_SLACK_ACCOUNTS: accounts.map(&:id).join(','), FRONTEND_URL: 'https://desk.example.com' }, &block)
  end

  def filed
    account.conversations.find_by!(display_id: response.parsed_body['conversation_id'])
  end

  def posted_marks
    Inclamo::CallConversation.where.not(slack_posted_at: nil).count
  end

  describe 'one message for a new call' do
    before { slack_on }

    it 'posts one message in the channel of the account\'s Slack integration' do
      turned_on_for(account) { file }

      expect(response).to have_http_status(:created)
      expect(posted.size).to eq(1)
      expect(posted.first).to include('channel' => channel, 'unfurl_links' => 'false', 'unfurl_media' => 'false')
      expect(posted_marks).to eq(1)
    end

    it 'posts nothing for the same call filed again' do
      turned_on_for(account) do
        file
        file(record: 'Another record', turns: [])
      end

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['found']).to be(true)
      expect(posted.size).to eq(1)
    end

    it 'posts once when the job runs twice' do
      turned_on_for(account) do
        file
        Inclamo::CallSlackThreadJob.perform_now(filed.id)
      end

      expect(posted.size).to eq(1)
    end

    it 'posts one message for each of two calls' do
      turned_on_for(account) do
        file
        file(call_id: 'c-18')
      end

      expect(posted.size).to eq(2)
    end

    it 'adds nothing to the conversation when someone replies to the message in Slack' do
      turned_on_for(account) { file }
      conversation = filed
      before = conversation.messages.count
      event = message_event.except(:files).merge(channel: channel, thread_ts: slack_answer[:ts], text: 'note: I will call back')

      Integrations::Slack::IncomingMessageBuilder.new(slack_message_stub.merge(event: event)).perform

      expect(conversation.reload.identifier).to be_nil
      expect(conversation.messages.count).to eq(before)
    end

    it 'keeps the call filed when Slack refuses the message, and logs the error\'s class only' do
      slack_answer.replace(ok: false, error: 'channel_not_found')
      allow(Rails.logger).to receive(:warn).and_call_original

      turned_on_for(account) { file }

      expect(response).to have_http_status(:created)
      expect(posted.size).to eq(1)
      expect(posted_marks).to eq(0)
      expect(Rails.logger).to have_received(:warn).with(/\A\[inclamo\] call conversation \d+: not posted to Slack: Slack::Web::Api::Errors::\w+\z/)
      expect(Integrations::Hook.last).to be_enabled
    end
  end

  describe 'nothing without the setting or the integration' do
    it 'posts nothing and queues nothing without the setting' do
      slack_on

      with_modified_env(INCLAMO_CALL_SLACK_ACCOUNTS: nil) do
        expect { post path, params: call, headers: bot_headers, as: :json }.not_to have_enqueued_job(Inclamo::CallSlackThreadJob)
      end

      expect(response).to have_http_status(:created)
      expect(posted).to be_empty
    end

    it 'posts nothing when the setting names other accounts only' do
      slack_on
      other = create(:account)

      turned_on_for(other) { file }

      expect(response).to have_http_status(:created)
      expect(posted).to be_empty
    end

    it 'posts nothing without a Slack integration, with the integration off, or without a channel' do
      turned_on_for(account) do
        file
        hook = slack_on(status: 'disabled')
        file(call_id: 'c-18')
        hook.update!(status: 'enabled', reference_id: nil)
        file(call_id: 'c-19')
      end

      expect(account.conversations.count).to eq(3)
      expect(posted).to be_empty
      expect(posted_marks).to eq(0)
    end

    it 'posts nothing when the setting was taken away before the job ran' do
      slack_on
      turned_on_for(account) { post path, params: call, headers: bot_headers, as: :json }

      with_modified_env(INCLAMO_CALL_SLACK_ACCOUNTS: nil) { perform_enqueued_jobs }

      expect(posted).to be_empty
    end
  end

  describe 'what the message holds' do
    before { slack_on }

    it 'holds no phone number, no email address, no turn and no link to the recording or the transcript' do
      turned_on_for(account) { file }

      text = posted.first['text']
      ['+15550100001', '+1 555 010 0001', '555 010 0001', '(555) 010-0001', '0100001', '+15550100100', '050 123 45 67',
       'anna@example.com', 'https://ai.example.com/calls/c-17', 'builder.example.com', '?call='].each { |part| expect(text).not_to include(part) }
      turns.each { |turn| expect(text).not_to include(turn[:text]) }
    end

    it 'holds the entry, the inbox, the duration, the outcome, the name, the record and the link' do
      turned_on_for(account) { file }

      expect(posted.first['text']).to eq(
        "*Call to the shop's number* · Phone · 3 min 12 s · Request for the team\n" \
        "Name: Anna\n" \
        "\n" \
        "Request for the team · Inbound call · [number removed] · 3 min 12 s\n" \
        "\n" \
        'Summary: a part is missing from order 1042. Call back on [number removed] or [number removed], or write to [email removed].' \
        "\n\n" \
        'Call card (transcript and recording): [link removed]' \
        "\n\n" \
        "<https://desk.example.com/app/accounts/#{account.id}/conversations/#{filed.display_id}|Open the conversation>"
      )
    end

    it 'leaves out the name of a contact the call was found on by its number, which the call did not give' do
      create(:contact, account: account, name: 'Anna Kowalska', phone_number: '+15550100001')

      turned_on_for(account) { file(caller: { phone: '+15550100001', name: 'Anna' }) }

      expect(response.parsed_body['matched_by']).to eq('phone')
      expect(posted.first['text']).not_to include('Name:')
      expect(posted.first['text']).not_to include('Kowalska')
    end

    it 'leaves out the name of a contact the call was found on by its email, such as the name Chatwoot made from the address' do
      create(:contact, account: account, name: 'anna.kowalska', email: 'anna.kowalska@example.com')

      turned_on_for(account) { file(caller: { phone: '+15550100009', email: 'anna.kowalska@example.com' }) }

      expect(response.parsed_body['matched_by']).to eq('email')
      expect(posted.first['text']).not_to include('Name:')
      expect(posted.first['text']).not_to include('kowalska')
    end

    it 'leaves out the name of a caller who gave none' do
      turned_on_for(account) { file(entry: 'web', line: nil, caller: {}) }

      expect(posted.first['text']).to start_with("*Call from the storefront button* · Phone · 3 min 12 s · Request for the team\n\n")
      expect(posted.first['text']).not_to include('Website visitor')
    end
  end
end
