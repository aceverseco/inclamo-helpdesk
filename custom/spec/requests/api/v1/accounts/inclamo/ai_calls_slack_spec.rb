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
  # The bodies Slack received, one per message. Slack takes each as a new
  # message, in the thread the body names, unless a refusal is set.
  let(:posted) { [] }
  let(:refusal) { {} }
  # Whole answers Slack gives first, one per message, before it takes any.
  let(:answers) { [] }
  let(:first_ts) { '1765600000.000100' }
  let(:slack_user) { { id: 'U0TEAM', profile: { email: 'agent@example.com', display_name: 'Team' }, real_name: 'Team', name: 'team' } }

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
    # A new contact with an email asks Gravatar for an avatar.
    stub_request(:get, /gravatar\.com/).to_return(status: 404)
    stub_request(:post, slack_url).to_return do |request|
      json = request.headers['Content-Type'].to_s.include?('json')
      body = (json ? JSON.parse(request.body) : Rack::Utils.parse_query(request.body)).transform_values(&:to_s)
      posted << body
      queued = answers.shift
      next queued if queued

      ts = format('1765600000.%06d', posted.size * 100)
      answer = refusal.presence || { ok: true, channel: channel, ts: ts, message: { ts: ts, thread_ts: body['thread_ts'].presence }.compact }
      { status: 200, body: answer.to_json, headers: { 'Content-Type' => 'application/json' } }
    end
    stub_request(:post, 'https://slack.com/api/users.info')
      .to_return(status: 200, body: { ok: true, user: slack_user }.to_json, headers: { 'Content-Type' => 'application/json' })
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

    it 'keeps the call filed when Slack refuses the message, and logs the error\'s class only' do
      refusal.replace(ok: false, error: 'channel_not_found')
      allow(Rails.logger).to receive(:warn).and_call_original

      turned_on_for(account) { file }

      expect(response).to have_http_status(:created)
      expect(posted.size).to eq(1)
      expect(posted_marks).to eq(0)
      expect(Rails.logger).to have_received(:warn).with(/\A\[inclamo\] call conversation \d+: not posted to Slack: Slack::Web::Api::Errors::\w+\z/)
      expect(Integrations::Hook.last).to be_enabled
    end
  end

  describe 'Slack\'s rate limit' do
    before { slack_on }

    def limited
      { status: 429, headers: { 'Retry-After' => '7' }, body: '' }
    end

    it 'tries the message again after the wait Slack names, and posts it once' do
      answers << limited

      turned_on_for(account) do
        post path, params: call, headers: bot_headers, as: :json
        freeze_time do
          Inclamo::CallSlackThreadJob.perform_now(filed.id)
          expect(Inclamo::CallSlackThreadJob).to have_been_enqueued.with(filed.id, 1).at(7.seconds.from_now)
        end
        expect(posted_marks).to eq(0)
        perform_enqueued_jobs
      end

      expect(posted.size).to eq(2)
      expect(posted_marks).to eq(1)
      expect(filed.reload.identifier).to eq('1765600000.000200')
    end

    it 'takes Slack\'s ratelimited error as its rate limit too' do
      answers << { status: 200, body: { ok: false, error: 'ratelimited' }.to_json, headers: { 'Content-Type' => 'application/json' } }

      turned_on_for(account) { file }

      expect(posted.size).to eq(2)
      expect(posted_marks).to eq(1)
    end

    it 'gives up after five more tries, and keeps the call filed' do
      6.times { answers << limited }
      allow(Rails.logger).to receive(:warn).and_call_original

      turned_on_for(account) { file }

      expect(response).to have_http_status(:created)
      expect(posted.size).to eq(6)
      expect(posted_marks).to eq(0)
      expect(Rails.logger).to have_received(:warn).with(/\A\[inclamo\] call conversation \d+: not posted to Slack after 6 tries\z/)
    end

    it 'does not try again after an error that may come after the message was posted' do
      answers << { status: 200, body: { ok: false, error: 'internal_error' }.to_json, headers: { 'Content-Type' => 'application/json' } }

      turned_on_for(account) { file }

      expect(posted.size).to eq(1)
      expect(posted_marks).to eq(0)
    end
  end

  describe 'the call\'s thread' do
    before { slack_on }

    def reply(text)
      event = message_event.except(:files).merge(user: slack_user[:id], channel: channel, thread_ts: first_ts, text: text, ts: '1765600009.000100')
      # The email job stays queued, so a spec sees whether it was queued.
      perform_enqueued_jobs(except: ConversationReplyEmailJob) do
        Integrations::Slack::IncomingMessageBuilder.new(slack_message_stub.merge(event: event)).perform
      end
    end

    it 'makes the message the thread of the call\'s conversation, where Chatwoot posts the conversation\'s later messages' do
      turned_on_for(account) do
        file
        perform_enqueued_jobs do
          filed.messages.create!(account: account, inbox: filed.inbox, message_type: :activity, content: 'Conversation was reopened')
        end
      end

      expect(filed.identifier).to eq(first_ts)
      expect(posted.size).to eq(2)
      expect(posted.first).not_to have_key('thread_ts')
      expect(posted.last['thread_ts']).to eq(first_ts)
      expect(posted.last['text']).to include('Conversation was reopened')
    end

    it 'never lets Chatwoot post the record in the thread, numbers and all' do
      turned_on_for(account) do
        file
        record_note = filed.messages.find_by!(private: true, sender_type: 'AgentBot')
        SendOnSlackJob.perform_now(record_note, Integrations::Hook.last)
      end

      expect(posted.size).to eq(1)
      expect(posted.map { |body| body['text'] }.join).not_to include('+15550100001')
    end

    it 'goes into the thread Chatwoot opened for the conversation first, and keeps that thread' do
      turned_on_for(account) do
        post path, params: call, headers: bot_headers, as: :json
        filed.update_columns(identifier: '1765500000.000100') # rubocop:disable Rails/SkipsModelValidations
        perform_enqueued_jobs
      end

      expect(posted.size).to eq(1)
      expect(posted.first['thread_ts']).to eq('1765500000.000100')
      expect(filed.reload.identifier).to eq('1765500000.000100')
    end

    it 'waits while Chatwoot posts a message of the same conversation, then posts once' do
      turned_on_for(account) do
        post path, params: call, headers: bot_headers, as: :json
        lock = format(Redis::Alfred::SLACK_MESSAGE_MUTEX, conversation_id: filed.id, reference_id: channel)
        Redis::LockManager.new.lock(lock)

        freeze_time do
          Inclamo::CallSlackThreadJob.perform_now(filed.id)
          # Later than Chatwoot's lock of one second lasts, so its thread is usually set by then.
          expect(Inclamo::CallSlackThreadJob).to have_been_enqueued.with(filed.id).at(a_value >= 3.seconds.from_now)
        end
        expect(posted).to be_empty
        expect(Inclamo::CallSlackThreadJob).to have_been_enqueued.with(filed.id).twice

        Redis::LockManager.new.unlock(lock)
        perform_enqueued_jobs
      end

      expect(posted.size).to eq(1)
      expect(filed.reload.identifier).to eq(first_ts)
    end

    it 'holds the lock for longer than Slack may take to answer, so a message Chatwoot posts meanwhile waits for the thread' do
      held = nil
      turned_on_for(account) do
        post path, params: call, headers: bot_headers, as: :json
        lock = format(Redis::Alfred::SLACK_MESSAGE_MUTEX, conversation_id: filed.id, reference_id: channel)
        stub_request(:post, slack_url).to_return do
          held = Redis::Alfred.ttl(lock)
          { status: 200, body: { ok: true, channel: channel, ts: first_ts }.to_json, headers: { 'Content-Type' => 'application/json' } }
        end
        perform_enqueued_jobs
      end

      # Slack may take 5 seconds to connect and 10 to answer.
      expect(held).to be > 15
      expect(filed.reload.identifier).to eq(first_ts)
    end

    it 'keeps the mark when the thread cannot be kept after Slack took the message, so the message is not posted twice' do
      allow(Conversation).to receive(:where).and_call_original
      allow(Conversation).to receive(:where).with(hash_including(identifier: [nil, ''])).and_raise(ActiveRecord::ConnectionTimeoutError)
      allow(Rails.logger).to receive(:warn).and_call_original

      turned_on_for(account) do
        file
        Inclamo::CallSlackThreadJob.perform_now(filed.id)
      end

      expect(posted.size).to eq(1)
      expect(posted_marks).to eq(1)
      expect(filed.reload.identifier).to be_nil
      expect(Rails.logger).to have_received(:warn).with(/posted to Slack, but its thread was not kept: ActiveRecord::ConnectionTimeoutError\z/)
    end

    it 'adds a reply in the thread to the call\'s conversation, as a private note when it starts with note:' do
      create(:user, account: account, email: 'agent@example.com')
      turned_on_for(account) { file }

      reply('note: I will call back at 3')

      note = filed.messages.reorder(:id).last
      expect(note).to have_attributes(private: true, message_type: 'outgoing', content: 'note: I will call back at 3')
      expect(note.sender.email).to eq('agent@example.com')
      expect(posted.size).to eq(1)
    end

    it 'keeps a reply that is not a note in the conversation, and sends the caller nothing' do
      turned_on_for(account) { file(caller: { phone: '+15550100001', email: 'anna@example.com', name: 'Anna' }) }

      expect { reply('I will call back at 3') }.not_to have_enqueued_job(ConversationReplyEmailJob)

      answer = filed.messages.reorder(:id).last
      expect(answer).to have_attributes(private: false, message_type: 'outgoing', content: 'I will call back at 3')
      expect(posted.size).to eq(1)
    end

    it 'emails such a reply to a caller with an email only where the account has email continuity on API inboxes' do
      account.enable_features!('email_continuity_on_api_channel')
      turned_on_for(account) { file(caller: { phone: '+15550100001', email: 'anna@example.com', name: 'Anna' }) }

      expect { reply('I will call back at 3') }.to have_enqueued_job(ConversationReplyEmailJob)
    end

    it 'keeps the call resolved and away from the AI agent after a reply in the thread' do
      create(:user, account: account, email: 'agent@example.com')
      turned_on_for(account) { file }

      reply('I will call back at 3')

      expect(record.reload.covers?(filed.inbox_id)).to be(false)
      expect(filed.reload.status).to eq('resolved')
      expect(filed.messages.reorder(:id).last.sender.email).to eq('agent@example.com')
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
