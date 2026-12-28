# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

RSpec.describe Inclamo::Ai::ServiceClient do
  include AiServiceStubs

  let(:client) { described_class.new }
  let(:code) { Inclamo::Ai::ConnectionCode.read(ai_code) }
  let(:body) { { contract: 1, account: { id: 1, name: 'Shop' } } }

  before { resolve_ai_service_publicly }

  describe '#register' do
    it 'sends the body with the code token and reads a 201' do
      stub = stub_ai_registration
      registration = client.register(code, body)

      expect(registration).to have_attributes(connection_id: 'conn-1', webhook_url: 'https://ai.example.com/webhooks/conn-1')
      expect(stub.with(headers: { 'Authorization' => 'Bearer one-time-token-for-specs', 'Content-Type' => 'application/json' },
                       body: body.to_json)).to have_been_requested
    end

    it 'turns a 4xx with a message into a refusal with the AI service message' do
      stub_ai_registration(status: 410, body: { error: 'expired', message: 'This connection code has expired.' })

      expect { client.register(code, body) }.to raise_error(Inclamo::Ai::Error::Refused, 'This connection code has expired.') { |error|
        expect(error.service_error).to eq('expired')
      }
    end

    it 'refuses in its own words when a 4xx has no message' do
      stub_ai_registration(status: 403, body: '<html>Forbidden</html>')

      expect { client.register(code, body) }.to raise_error(Inclamo::Ai::Error::Refused, I18n.t('inclamo.ai_connection.errors.refused_without_message'))
    end

    it 'takes a 5xx as no answer' do
      stub_ai_registration(status: 503, body: { error: 'down' })

      expect { client.register(code, body) }.to raise_error(Inclamo::Ai::Error::NotAnswered)
    end

    it 'takes a timeout as no answer' do
      stub_request(:post, "#{AiServiceStubs::AI_SERVICE_URL}/connections").to_timeout

      expect { client.register(code, body) }.to raise_error(Inclamo::Ai::Error::NotAnswered)
    end

    it 'takes a refused connection as no answer' do
      stub_request(:post, "#{AiServiceStubs::AI_SERVICE_URL}/connections").to_raise(Errno::ECONNREFUSED)

      expect { client.register(code, body) }.to raise_error(Inclamo::Ai::Error::NotAnswered)
    end

    it 'takes a 201 without a webhook address, or with an HTTP one, as no answer, keeping the id to remove it' do
      stub_ai_registration(body: { connection_id: 'conn-9', webhook_url: 'http://ai.example.com/hook' })

      expect { client.register(code, body) }.to raise_error(Inclamo::Ai::Error::NotAnswered) { |error| expect(error.connection_id).to eq('conn-9') }
    end

    it 'does not follow a redirect' do
      stub_request(:post, "#{AiServiceStubs::AI_SERVICE_URL}/connections").to_return(status: 307, headers: { 'Location' => 'https://elsewhere.example.com/connections' })

      expect { client.register(code, body) }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      expect(a_request(:post, 'https://elsewhere.example.com/connections')).not_to have_been_made
    end

    it 'refuses a private address unless private networks are allowed' do
      allow(described_class).to receive(:resolver).and_return(->(_host) { [IPAddr.new('10.0.0.7')] })
      stub = stub_ai_registration

      expect { client.register(code, body) }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      expect(stub).not_to have_been_requested
    end
  end

  describe '#remove' do
    it 'deletes the connection with the given token' do
      stub = stub_ai_removal

      expect(client.remove(service_url: AiServiceStubs::AI_SERVICE_URL, connection_id: 'conn-1', token: 'bot-token')).to be(true)
      expect(stub.with(headers: { 'Authorization' => 'Bearer bot-token' })).to have_been_requested
    end

    it 'raises when the AI service does not take it' do
      stub_ai_removal(status: 500)

      expect { client.remove(service_url: AiServiceStubs::AI_SERVICE_URL, connection_id: 'conn-1', token: 'bot-token') }.to raise_error(Inclamo::Ai::Error::NotAnswered)
    end
  end

  # agent-inbox-selection; docs/ai-connector.md §1.4.
  describe '#change_inboxes' do
    let(:url) { "#{AiServiceStubs::AI_SERVICE_URL}/connections/conn-1/inboxes" }

    def change(inbox_ids = [3, 5])
      client.change_inboxes(service_url: "#{AiServiceStubs::AI_SERVICE_URL}/", connection_id: 'conn-1', token: 'bot-token', inbox_ids: inbox_ids)
    end

    it "puts the whole list with the bot's token and takes any 2xx, without reading its body" do
      stub = stub_request(:put, url).to_return(status: 204)

      expect(change).to be(true)
      expect(stub.with(headers: { 'Authorization' => 'Bearer bot-token', 'Content-Type' => 'application/json' },
                       body: { contract: 1, inbox_ids: [3, 5] }.to_json)).to have_been_requested
      stub_request(:put, url).to_return(status: 200, body: 'not json')
      expect(change([])).to be(true)
      expect(a_request(:put, url).with(body: { contract: 1, inbox_ids: [] }.to_json)).to have_been_made
    end

    it 'takes 404, 405 and 501 as an AI service without the call' do
      [404, 405, 501].each do |status|
        stub_request(:put, url).to_return(status: status, body: { error: 'not_found', message: 'No such route' }.to_json)

        expect { change }.to raise_error(Inclamo::Ai::Error::ChangeUnsupported)
      end
    end

    it "turns another 4xx into a refusal with the AI service's message, cut to the limit" do
      stub_request(:put, url).to_return(status: 422, body: { error: 'plan_limit', message: "  #{'x' * 600}  " }.to_json, headers: AiServiceStubs::AI_JSON_HEADERS)

      expect { change }.to raise_error(Inclamo::Ai::Error::Refused) { |error|
        expect(error.message).to eq('x' * Inclamo::Ai::ServiceClient::MAX_MESSAGE)
        expect(error.service_error).to eq('plan_limit')
      }
    end

    it 'refuses in its own words when a 4xx has no message' do
      stub_request(:put, url).to_return(status: 409, body: '')

      expect { change }.to raise_error(Inclamo::Ai::Error::Refused, I18n.t('inclamo.ai_connection.errors.refused_change_without_message'))
    end

    it 'takes a 5xx and a timeout as no answer' do
      stub_request(:put, url).to_return(status: 503)
      expect { change }.to raise_error(Inclamo::Ai::Error::NotAnswered)

      stub_request(:put, url).to_timeout
      expect { change }.to raise_error(Inclamo::Ai::Error::NotAnswered)
    end

    it 'does not follow a redirect' do
      stub_request(:put, url).to_return(status: 307, headers: { 'Location' => 'https://elsewhere.example.com/inboxes' })

      expect { change }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      expect(a_request(:put, 'https://elsewhere.example.com/inboxes')).not_to have_been_made
    end

    it 'refuses a private address unless private networks are allowed' do
      allow(described_class).to receive(:resolver).and_return(->(_host) { [IPAddr.new('10.0.0.7')] })
      stub = stub_request(:put, url).to_return(status: 204)

      expect { change }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      expect(stub).not_to have_been_requested
    end
  end

  # A voice session for a website visitor; docs/ai-connector.md §1.5.
  describe '#voice_session' do
    let(:url) { "#{AiServiceStubs::AI_SERVICE_URL}/connections/conn-1/voice-sessions" }
    let(:visitor) { { ip: '203.0.113.7', time_zone: 'Europe/Kyiv' } }
    let(:session) { { server_url: 'wss://media.example.test', participant_token: 'session-token-for-specs', room: 'web-room-1' } }

    def ask
      client.voice_session(service_url: "#{AiServiceStubs::AI_SERVICE_URL}/", connection_id: 'conn-1', token: 'bot-token', inbox_id: 17,
                           visitor: visitor, time_limit: 15)
    end

    def answer(status, body = {}, headers = {})
      stub_request(:post, url)
        .to_return(status: status, body: body.is_a?(String) ? body : body.to_json, headers: AiServiceStubs::AI_JSON_HEADERS.merge(headers))
    end

    it "posts the inbox and the visitor with the bot's token and reads the session of a 201" do
      stub = answer(201, session)

      expect(ask).to have_attributes(session)
      expect(stub.with(headers: { 'Authorization' => 'Bearer bot-token', 'Content-Type' => 'application/json' },
                       body: { contract: 1, inbox_id: 17, visitor: visitor }.to_json)).to have_been_requested
    end

    it 'takes a 201 without a WSS media server, a token or a room as no session' do
      [session.merge(server_url: 'https://media.example.test'), session.merge(server_url: 'ws://media.example.test'),
       session.except(:participant_token), session.merge(room: ''), session.merge(participant_token: 'x' * 8193)].each do |body|
        answer(201, body)

        expect { ask }.to raise_error(Inclamo::Ai::Error::VoiceUnavailable) { |error| expect(error.reason).to eq('malformed') }
      end
    end

    it 'takes WS where private networks are allowed (a test stack)' do
      allow(Inclamo::Ai).to receive(:private_network_allowed?).and_return(true)
      answer(201, session.merge(server_url: 'ws://stand-in:8090/media'))

      expect(ask.server_url).to eq('ws://stand-in:8090/media')
    end

    it 'passes a 429 on with the seconds to wait: from the body, the header, or a minute, at most an hour' do
      { [{ retry_after: 120 }, {}] => 120, [{ retry_after: 2.5 }, {}] => 3, [{}, { 'Retry-After' => '30' }] => 30,
        [{}, {}] => 60, [{ retry_after: 86_400 }, {}] => 3600, [{ retry_after: 0 }, {}] => 1 }.each do |(body, headers), seconds|
        answer(429, body, headers)

        expect { ask }.to raise_error(Inclamo::Ai::Error::VoiceCapped) { |error| expect(error.retry_after).to eq(seconds) }
      end
    end

    it 'says why there is no session for every other 4xx' do
      { [404, {}] => 'unsupported', [405, {}] => 'unsupported', [501, {}] => 'unsupported', [401, {}] => 'unauthorized',
        [403, { error: 'inbox_not_connected' }] => 'inbox_not_connected', [409, { error: 'not_served', message: 'No plan.' }] => 'not_served',
        [409, { error: 'no_agent' }] => 'no_agent', [409, '<html>'] => 'refused_409',
        [400, { error: 'Bad Thing' }] => 'refused_400' }.each do |(status, body), reason|
        answer(status, body)

        expect { ask }.to raise_error(Inclamo::Ai::Error::VoiceUnavailable) { |error| expect(error.reason).to eq(reason) }
      end
    end

    it 'takes a 409, and no other refusal, as "not now", with the moment it names when that reads' do
      { { available_at: '2027-02-01T00:00:00Z' } => Time.utc(2027, 2, 1), { available_at: '2027-02-01T02:00:00.000+02:00' } => Time.utc(2027, 2, 1),
        { available_at: '2027-02-01T00:00:00' } => nil, { available_at: 1_801_440_000 } => nil, {} => nil }.each do |body, moment|
        answer(409, { error: 'allowance_used' }.merge(body))

        expect { ask }.to raise_error(Inclamo::Ai::Error::VoiceNotNow) { |error|
          expect(error).to have_attributes(reason: 'allowance_used', available_at: moment)
        }
      end
      [400, 401, 403, 404, 501].each do |status|
        answer(status, available_at: '2027-02-01T00:00:00Z')
        expect { ask }.to raise_error(an_instance_of(Inclamo::Ai::Error::VoiceUnavailable))
      end
    end

    it 'takes a 5xx, another 2xx, a timeout and a redirect as no answer' do
      [500, 503, 200].each do |status|
        answer(status, session)
        expect { ask }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      end
      stub_request(:post, url).to_timeout
      expect { ask }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      stub_request(:post, url).to_return(status: 307, headers: { 'Location' => 'https://elsewhere.example.com/voice-sessions' })
      expect { ask }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      expect(a_request(:post, 'https://elsewhere.example.com/voice-sessions')).not_to have_been_made
    end
  end

  # The merchant's personas; docs/ai-connector.md §1.6.
  describe '#personas and #change_personas' do
    let(:url) { "#{AiServiceStubs::AI_SERVICE_URL}/connections/conn-1/personas" }
    let(:place) { { service_url: "#{AiServiceStubs::AI_SERVICE_URL}/", connection_id: 'conn-1', token: 'bot-token' } }
    let(:persona) { { slug: 'order_status', name: 'Order status', description: 'Where an order is.', enabled: true, starts: false, switchable: true } }
    let(:agent) { { agent_id: 'auto_parts_chat_m42', channel: 'chat', personas: [persona] } }

    def answer(method, status, body)
      stub_request(method, url).to_return(status: status, body: body.is_a?(String) ? body : body.to_json, headers: AiServiceStubs::AI_JSON_HEADERS)
    end

    def change(enabled = { 'order_status' => false })
      client.change_personas(**place, agent_id: 'auto_parts_chat_m42', enabled: enabled)
    end

    it "reads the agents with the bot's token and passes on only what reads" do
      stub = answer(:get, 200, contract: 1, agents: [
                      agent.merge(extra: 'kept out',
                                  personas: [persona.merge(task: 'never read'), persona.merge(slug: 'Bad Slug'), persona.merge(enabled: 'yes'),
                                             persona.merge(slug: 'handoff', name: ' ', description: nil)]),
                      agent.merge(channel: 'sms'), agent.except(:agent_id), 'not an agent'
                    ])
      listed = persona.transform_keys(&:to_s)

      expect(client.personas(**place)).to eq([{ 'agent_id' => 'auto_parts_chat_m42', 'channel' => 'chat',
                                                'personas' => [listed, listed.merge('slug' => 'handoff', 'name' => 'handoff', 'description' => '')] }])
      expect(stub.with(headers: { 'Authorization' => 'Bearer bot-token' })).to have_been_requested
    end

    it "puts the agent and the personas whose state it sets with the bot's token, and reads the agent after the change" do
      stub = answer(:put, 200, agent.merge(personas: [persona.merge(enabled: false)]))

      expect(change['personas'].first).to include('slug' => 'order_status', 'enabled' => false)
      expect(stub.with(headers: { 'Authorization' => 'Bearer bot-token', 'Content-Type' => 'application/json' },
                       body: { contract: 1, agent_id: 'auto_parts_chat_m42', enabled: { order_status: false } }.to_json)).to have_been_requested
    end

    it 'takes 404, 405 and 501 as an AI service without the calls' do
      [404, 405, 501].each do |status|
        answer(:get, status, { error: 'not_found' })
        answer(:put, status, { error: 'not_found' })

        expect { client.personas(**place) }.to raise_error(Inclamo::Ai::Error::PersonasUnsupported)
        expect { change }.to raise_error(Inclamo::Ai::Error::PersonasUnsupported)
      end
    end

    it "turns another 4xx into a refusal with the AI service's message, or its own words without one" do
      answer(:put, 422, { error: 'persona_locked', message: 'The handoff persona cannot be switched off.' })
      expect { change('handoff' => false) }.to raise_error(Inclamo::Ai::Error::Refused, 'The handoff persona cannot be switched off.') { |error|
        expect(error.service_error).to eq('persona_locked')
      }

      answer(:get, 401, '<html>')
      expect { client.personas(**place) }.to raise_error(Inclamo::Ai::Error::Refused,
                                                         I18n.t('inclamo.ai_connection.errors.refused_personas_without_message'))
    end

    it 'takes a 200 without agents, another status, a timeout and a redirect as no answer' do
      [[200, { contract: 1 }], [200, '<html>'], [500, {}], [204, '']].each do |status, body|
        answer(:get, status, body)
        expect { client.personas(**place) }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      end
      [[200, { agent_id: 'auto_parts_chat_m42' }], [503, {}]].each do |status, body|
        answer(:put, status, body)
        expect { change }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      end
      stub_request(:get, url).to_timeout
      expect { client.personas(**place) }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      stub_request(:get, url).to_return(status: 307, headers: { 'Location' => 'https://elsewhere.example.com/personas' })
      expect { client.personas(**place) }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      expect(a_request(:get, 'https://elsewhere.example.com/personas')).not_to have_been_made
    end
  end

  describe '#comment_turn' do
    let(:url) { "#{AiServiceStubs::AI_SERVICE_URL}/connections/conn-1/comment-turns" }

    def ask
      client.comment_turn(service_url: "#{AiServiceStubs::AI_SERVICE_URL}/", connection_id: 'conn-1', token: 'bot-token', turn: { turn_id: 'turn-1' })
    end

    def answer(status, body = '')
      stub_request(:post, url).to_return(status: status, body: body.is_a?(String) ? body : body.to_json, headers: AiServiceStubs::AI_JSON_HEADERS)
    end

    it "posts the turn with the bot's token and takes a 202 as taken" do
      stub = answer(202)

      expect(ask).to be(true)
      expect(stub.with(headers: { 'Authorization' => 'Bearer bot-token', 'Content-Type' => 'application/json' },
                       body: { contract: 1, turn_id: 'turn-1' }.to_json)).to have_been_requested
    end

    it 'takes 404, 405 and 501 as an AI service without the call' do
      [404, 405, 501].each do |status|
        answer(status, { error: 'not_found' })
        expect { ask }.to raise_error(Inclamo::Ai::Error::CommentsUnsupported)
      end
    end

    it 'turns another 4xx into a refusal, but not one that asks to come back later' do
      [400, 401, 403, 422].each do |status|
        answer(status, { error: 'not_served' })
        expect { ask }.to raise_error(Inclamo::Ai::Error::Refused) { |error| expect(error.service_error).to eq('not_served') }
      end
      answer(429)
      expect { ask }.to raise_error(Inclamo::Ai::Error::NotAnswered)
    end

    it 'takes any other status, a redirect and a timeout as no answer' do
      [200, 201, 204, 500, 503].each do |status|
        answer(status)
        expect { ask }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      end
      stub_request(:post, url).to_return(status: 307, headers: { 'Location' => 'https://elsewhere.example.com/turns' })
      expect { ask }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      stub_request(:post, url).to_timeout
      expect { ask }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      expect(a_request(:any, /elsewhere/)).not_to have_been_made
    end
  end
end
