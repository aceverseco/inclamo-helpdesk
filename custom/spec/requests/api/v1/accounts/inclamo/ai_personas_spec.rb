# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

# Capability agent-personas: the AI agent page reads the merchant's personas
# and switches them through the AI service (docs/ai-connector.md §1.6).
RSpec.describe 'Inclamo AI agent personas API', type: :request do
  include AiServiceStubs

  let(:account) { create(:account) }
  let!(:admin) { create(:user, account: account, role: :administrator) }
  let!(:agent_user) { create(:user, account: account, role: :agent) }
  let(:website) { create(:inbox, account: account, name: 'Website') }
  let(:path) { "/api/v1/accounts/#{account.id}/inclamo/ai/connection/personas" }
  let(:told) { [] }
  let(:personas) do
    [
      { slug: 'parts_finder', name: 'Parts finder', description: 'Finds the right part.', enabled: true, starts: true, switchable: true },
      { slug: 'order_status', name: 'Order status', description: 'Where an order is.', enabled: true, starts: false, switchable: true },
      { slug: 'handoff', name: 'Handoff to the team', description: '', enabled: true, starts: false, switchable: false }
    ]
  end
  let(:chat) { { agent_id: 'auto_parts_chat_m42', channel: 'chat', personas: personas } }
  let(:voice) { { agent_id: 'auto_parts_inbound_m42', channel: 'voice', personas: personas } }

  before { resolve_ai_service_publicly }

  def body
    response.parsed_body
  end

  # Rows of every table: a read of the personas writes none.
  def row_counts
    connection = ActiveRecord::Base.connection
    connection.tables.index_with { |table| connection.select_value("SELECT COUNT(*) FROM #{connection.quote_table_name(table)}") }
  end

  def read(user: admin)
    get path, headers: user.create_new_auth_token, as: :json
  end

  def put_personas(params, user: admin)
    put path, params: params, headers: user.create_new_auth_token, as: :json
  end

  context 'with a connection' do
    let!(:record) { connect_ai_agent(account, [website]) }

    it "lists the agents and their personas as the AI service gives them, with the bot's token, and keeps nothing" do
      stub = stub_ai_personas(body: { contract: 1, agents: [chat, voice] })
      tables = row_counts

      read

      expect(response).to have_http_status(:ok)
      expect(body['supported']).to be(true)
      expect(body['agents'].map { |entry| [entry['agent_id'], entry['channel']] }).to eq([%w[auto_parts_chat_m42 chat], %w[auto_parts_inbound_m42 voice]])
      expect(body['agents'].first['personas'].first).to eq(personas.first.transform_keys(&:to_s))
      token = AgentBot.find(record.agent_bot_id).access_token.token
      expect(stub.with(headers: { 'Authorization' => "Bearer #{token}" })).to have_been_requested
      expect(response.body).not_to include(token)
      expect(row_counts).to eq(tables)
    end

    it 'says the agent does not support personas when the AI service has no such call' do
      stub_ai_personas(status: 404, body: { error: 'not_found', message: 'This AI service does not support personas.' })

      read

      expect(response).to have_http_status(:ok)
      expect(body).to eq('supported' => false, 'agents' => [])
    end

    it 'says the agent is not connected when the AI service does not have the connection' do
      unknown = { status: 404, body: { error: 'unknown_connection', message: 'No such connection.' } }
      stub_ai_personas(**unknown)
      stub_ai_persona_change(**unknown, told: told)

      read
      expect(response).to have_http_status(:not_found)
      expect(body['error']).to eq('not_connected')
      put_personas({ agent_id: 'auto_parts_chat_m42', enabled: { order_status: false } })
      expect(response).to have_http_status(:not_found)
      expect(body['error']).to eq('not_connected')
    end

    it 'writes who switched which personas into the log, and nothing of a switch the AI service refused' do
      logged = []
      allow(Rails.logger).to receive(:info) { |*args, &block| logged << (args.first || block&.call).to_s }
      switched = -> { logged.grep(/personas of account/) }

      stub_ai_persona_change(status: 422, body: { error: 'persona_locked', message: 'Not now.' })
      put_personas({ agent_id: 'auto_parts_chat_m42', enabled: { order_status: false } })
      expect(switched.call).to eq([])

      stub_ai_persona_change(body: chat)
      put_personas({ agent_id: 'auto_parts_chat_m42', enabled: { order_status: false, parts_finder: true } })
      expect(switched.call).to eq(
        ["[inclamo] the AI agent's personas of account #{account.id} were switched by user #{admin.id}: order_status off, parts_finder on"]
      )
    end

    it 'switches the personas named and answers the agent as the AI service leaves it' do
      stub_ai_persona_change(body: chat.merge(personas: [personas[0], personas[1].merge(enabled: false), personas[2]]), told: told)

      put_personas({ agent_id: 'auto_parts_chat_m42', enabled: { order_status: false } })

      expect(response).to have_http_status(:ok)
      expect(told).to eq([{ 'contract' => 1, 'agent_id' => 'auto_parts_chat_m42', 'enabled' => { 'order_status' => false } }])
      expect(body['supported']).to be(true)
      expect(body['agent']['personas'].map { |entry| [entry['slug'], entry['enabled']] })
        .to eq([['parts_finder', true], ['order_status', false], ['handoff', true]])
    end

    it "shows the AI service's refusal and its code" do
      stub_ai_persona_change(status: 422, body: { error: 'persona_locked', message: 'The handoff persona cannot be switched off.' }, told: told)

      put_personas({ agent_id: 'auto_parts_chat_m42', enabled: { handoff: false } })

      expect(response).to have_http_status(:unprocessable_entity)
      expect(body).to include('error' => 'refused', 'message' => 'The handoff persona cannot be switched off.', 'service_error' => 'persona_locked')
    end

    it 'says the agent does not support personas, or that the AI service did not answer' do
      stub_ai_persona_change(status: 501, told: told)
      put_personas({ agent_id: 'auto_parts_chat_m42', enabled: { order_status: false } })
      expect(response).to have_http_status(:unprocessable_entity)
      expect(body['error']).to eq('personas_unsupported')

      stub_ai_personas(status: 503, body: {})
      read
      expect(response).to have_http_status(:bad_gateway)
      expect(body['error']).to eq('not_answered')
    end

    it 'refuses a change that names no agent or no persona with on or off, without asking the AI service' do
      stub_ai_persona_change(told: told)
      [{ enabled: { order_status: false } }, { agent_id: '', enabled: { order_status: false } }, { agent_id: 'x' * 129, enabled: { order_status: false } },
       { agent_id: 'auto_parts_chat_m42' }, { agent_id: 'auto_parts_chat_m42', enabled: {} },
       { agent_id: 'auto_parts_chat_m42', enabled: { order_status: 'off' } }, { agent_id: 'auto_parts_chat_m42', enabled: { 'Order Status' => false } },
       { agent_id: 'auto_parts_chat_m42', enabled: ['order_status'] }].each do |params|
        put_personas(params)

        expect(response).to have_http_status(:unprocessable_entity), params.inspect
        expect(body['error']).to eq('invalid_personas')
      end
      expect(told).to eq([])
    end

    it 'refuses an agent of the team, and asks the AI service nothing' do
      read_stub = stub_ai_personas(body: { contract: 1, agents: [chat] })
      stub_ai_persona_change(told: told)

      read(user: agent_user)
      expect(response).to have_http_status(:forbidden)
      put_personas({ agent_id: 'auto_parts_chat_m42', enabled: { order_status: false } }, user: agent_user)
      expect(response).to have_http_status(:forbidden)
      expect(body['error']).to eq('forbidden')
      expect(read_stub).not_to have_been_requested
      expect(told).to eq([])
    end
  end

  it 'has every sentence of the AI connection in Ukrainian and speaks the language of the account' do
    errors = %i[en uk].index_with { |locale| I18n.t('inclamo.ai_connection.errors', locale: locale) }
    expect(errors[:uk].keys).to eq(errors[:en].keys)
    expect(errors[:uk].values & errors[:en].values).to eq([])

    account.update!(locale: 'uk')
    read
    expect(body['message']).to eq(errors[:uk][:not_connected])
  end

  it 'answers an account without a connection as not connected, and asks the AI service nothing' do
    read_stub = stub_ai_personas
    change_stub = stub_ai_persona_change

    read
    expect(response).to have_http_status(:not_found)
    expect(body['error']).to eq('not_connected')
    put_personas({ agent_id: 'auto_parts_chat_m42', enabled: { order_status: false } })
    expect(response).to have_http_status(:not_found)
    expect(read_stub).not_to have_been_requested
    expect(change_stub).not_to have_been_requested
  end
end
