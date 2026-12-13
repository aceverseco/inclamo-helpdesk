# frozen_string_literal: true

require 'rails_helper'
require 'rake'

RSpec.describe 'inclamo:ai:connect_calls_only', type: :request do
  let(:account) { create(:account, name: 'Own Website') }
  let!(:admin) { create(:user, account: account, role: :administrator) }
  let(:service_url) { 'https://calls.example.com' }
  let(:task) do
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    load Rails.root.join('custom/lib/tasks/inclamo_ai.rake') unless Rake::Task.task_defined?('inclamo:ai:connect_calls_only')
    Rake::Task['inclamo:ai:connect_calls_only'].tap(&:reenable)
  end

  def connect(account_id = account.id, url = service_url)
    task.reenable
    task.invoke(account_id.to_s, url)
  end

  # What the task printed, for a run that succeeds.
  def printed
    original = $stdout
    $stdout = StringIO.new
    yield
    $stdout.string
  ensure
    $stdout = original
  end

  def record
    Inclamo::AiConnection.find_by(account_id: account.id)
  end

  def file_call(token)
    post "/api/v1/accounts/#{account.id}/inclamo/calls",
         params: { call_id: 'web-1', entry: 'web', ended_at: '2026-12-01T10:00:00Z', duration: 30, outcome: 'resolved',
                   needs_team: false, record: 'Resolved by the agent. Summary: asked about prices.' },
         headers: { 'api_access_token' => token }, as: :json
  end

  it 'connects an account without a store for calls only: a Phone inbox, a bot without an address and no inbox of the agent' do
    text = printed { connect }

    expect(text).to include("Account #{account.id} is connected for calls only: Phone inbox #{record.phone_inbox_id}")
    expect(record).to have_attributes(state: 'connected', connected_via: 'operator', connected_by: nil, connection_id: nil,
                                      inbox_ids: [], service_url: service_url)
    expect(record.phone_inbox).to have_attributes(name: 'Phone', channel_type: 'Channel::Api')
    expect(record.phone_inbox.channel.webhook_url).to be_blank
    expect(record.agent_bot).to have_attributes(name: 'AI agent', outgoing_url: nil)
    expect(AgentBotInbox.where(agent_bot_id: record.agent_bot_id)).to be_empty
    expect(account.labels.pluck(:title)).to include('inclamo_call', 'inclamo_handover')
    keys = Inclamo::Ai::Calls::Attributes::DEFINITIONS.keys
    expect(account.custom_attribute_definitions.conversation_attribute.where(attribute_key: keys).count).to eq(keys.size)
  end

  it 'says where the bot\'s token is shown and never prints the token or the secret' do
    text = printed { connect }

    bot = record.agent_bot
    expect(text).to include('Settings → Bots → "AI agent" → Edit')
    expect(text).not_to include(bot.access_token.token)
    expect(text).not_to include(bot.secret)
  end

  it 'lets the service file a call into the Phone inbox with the bot\'s token' do
    printed { connect }

    file_call(record.agent_bot.access_token.token)

    expect(response).to have_http_status(:created)
    expect(account.conversations.sole.inbox_id).to eq(record.phone_inbox_id)
  end

  it 'refuses an account that is already connected and changes nothing' do
    printed { connect }

    expect { connect }.to raise_error(SystemExit).and output(/Not connected: account #{account.id} is already connected/).to_stderr
    expect(AgentBot.where(account_id: account.id).count).to eq(1)
    expect(account.inboxes.count).to eq(1)
  end

  it 'refuses without encryption keys and makes nothing' do
    allow(Chatwoot).to receive(:encryption_configured?).and_return(false)

    expect { connect }.to raise_error(SystemExit).and output(/encryption is not configured/).to_stderr
    expect(record).to be_nil
    expect(AgentBot.where(account_id: account.id)).to be_empty
    expect(account.inboxes).to be_empty
  end

  it 'refuses an account that does not exist, a suspended account, and an address that is not HTTPS' do
    expect { connect(0) }.to raise_error(SystemExit).and output(/no account "0"/).to_stderr
    expect { connect('first') }.to raise_error(SystemExit).and output(/no account "first"/).to_stderr
    expect { connect(account.id, 'ftp://calls.example.com') }.to raise_error(SystemExit).and output(/HTTPS/).to_stderr
    expect { connect(account.id, '') }.to raise_error(SystemExit).and output(/HTTPS/).to_stderr
    account.update!(status: :suspended)
    expect { connect }.to raise_error(SystemExit).and output(/suspended/).to_stderr

    expect(Inclamo::AiConnection.count).to eq(0)
    expect(AgentBot.where(account_id: account.id)).to be_empty
  end

  it 'takes the Phone inbox of an earlier connection again' do
    printed { connect }
    phone_inbox_id = record.phone_inbox_id
    Inclamo::Ai::Disconnect.call(account: account)

    printed { connect }

    expect(record.reload).to have_attributes(state: 'connected', phone_inbox_id: phone_inbox_id)
    expect(account.inboxes.count).to eq(1)
  end

  it 'is disconnected on the AI agent page without asking any AI service, and the bot\'s token stops working' do
    printed { connect }
    token = record.agent_bot.access_token.token

    delete "/api/v1/accounts/#{account.id}/inclamo/ai/connection", headers: admin.create_new_auth_token, as: :json

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('state' => 'disconnected', 'ai_service_told' => false)
    expect(record.reload).to have_attributes(state: 'disconnected', removal_error: 'no_connection_id')
    file_call(token)
    expect(response).to have_http_status(:unauthorized)
  end

  it 'cannot be given an inbox on the AI agent page, so no chat waits for a bot that is sent nothing' do
    printed { connect }
    website = create(:channel_widget, account: account).inbox

    patch "/api/v1/accounts/#{account.id}/inclamo/ai/connection", params: { inbox_ids: [website.id] }, headers: admin.create_new_auth_token, as: :json

    expect([response.status, response.parsed_body['error']]).to eq([422, 'change_unsupported'])
    expect(AgentBotInbox.where(inbox_id: website.id)).to be_empty
    expect(record.reload.inbox_ids).to eq([])
  end

  it 'shows the connection on the AI agent page as made by the operator, for calls only' do
    printed { connect }

    get "/api/v1/accounts/#{account.id}/inclamo/ai/connection", headers: admin.create_new_auth_token, as: :json

    expect(response.parsed_body).to include('connected' => true, 'state' => 'connected')
    expect(response.parsed_body['connection']).to include('connected_via' => 'operator', 'connected_by' => nil, 'inbox_ids' => [])
  end
end
