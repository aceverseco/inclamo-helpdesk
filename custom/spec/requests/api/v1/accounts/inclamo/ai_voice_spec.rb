# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

# Capability widget-voice-availability: the AI service says that it can take no
# voice calls for now, or that it can again (docs/ai-connector.md §5.9).
RSpec.describe 'Inclamo AI agent: whether voice is available', type: :request do
  include AiServiceStubs

  let(:account) { create(:account) }
  let!(:admin) { create(:user, account: account, role: :administrator) }
  let!(:website) { create(:channel_widget, account: account).inbox }
  let!(:second_website) { create(:channel_widget, account: account).inbox }
  let!(:record) { connect_ai_agent(account, [website, second_website]) }
  let(:bot) { AgentBot.find(record.agent_bot_id) }
  let(:path) { "/api/v1/accounts/#{account.id}/inclamo/ai/voice" }
  let(:now) { Time.utc(2027, 1, 20, 12) }
  let(:next_month) { '2027-02-01T00:00:00Z' }
  let(:off) { { contract: 1, available: false, until: next_month, reason: 'allowance_used' } }
  let(:available) { { contract: 1, available: true } }

  around { |example| with_modified_env(INCLAMO_WIDGET_VOICE_ACCOUNTS: account.id.to_s) { example.run } }

  before do
    [website, second_website].each { |inbox| Inclamo::WebsiteWidget.create!(account: account, inbox: inbox, settings: { 'voice' => true }) }
    travel_to(now)
  end

  after { travel_back }

  # The AI service's message, as text when it is no JSON on purpose.
  def tell(message, credential: bot.access_token.token, to: path)
    headers = { 'CONTENT_TYPE' => 'application/json' }
    headers['api_access_token'] = credential if credential
    put to, params: message.is_a?(String) ? message : message.to_json, headers: headers
    [response.status, response.parsed_body]
  end

  # Whether a page of each website loaded now offers the button.
  def offered
    [website, second_website].map { |inbox| Inclamo::WebsiteWidget.for_public(inbox)['voice'] }
  end

  def kept
    record.reload.attributes
  end

  # The lines the overlay writes to the log from now on.
  def logged_lines
    lines = []
    %i[info warn].each do |level|
      allow(Rails.logger).to receive(level).and_wrap_original do |original, *args, &block|
        lines << args.first if args.first.is_a?(String) && args.first.start_with?('[inclamo]')
        original.call(*args, &block)
      end
    end
    lines
  end

  describe 'a message' do
    it 'hides the button in every inbox of the account until the moment it names, which brings it back by itself' do
      expect(offered).to eq([true, true])

      expect(tell(off)).to eq([200, { 'available' => false, 'until' => next_month, 'reason' => 'allowance_used' }])
      expect(offered).to eq([false, false])

      travel_to(Time.utc(2027, 1, 31, 23, 59, 59))
      expect(offered).to eq([false, false])
      travel_to(Time.utc(2027, 2, 1))
      expect(offered).to eq([true, true])
    end

    it 'reads the moment in any zone and answers it in UTC' do
      answer = tell(off.merge(until: '2027-02-01T02:00:00+02:00'))

      expect(answer).to eq([200, { 'available' => false, 'until' => next_month, 'reason' => 'allowance_used' }])
      expect(record.reload.voice_off_until).to eq(Time.utc(2027, 2, 1))
    end

    it 'without a moment hides the button until the AI service says otherwise' do
      [off.except(:until), off.merge(until: nil)].each do |message|
        travel_to(now)
        expect(tell(message.merge(reason: 'paused'))).to eq([200, { 'available' => false, 'until' => nil, 'reason' => 'paused' }])
        travel_to(now + 1.year)
        expect(offered).to eq([false, false])

        expect(tell(available)).to eq([200, { 'available' => true }])
        expect(offered).to eq([true, true])
      end
    end

    it 'takes a moment that has passed, or passes now, as voice available' do
      ['2027-01-20T12:00:00Z', '2027-01-01T00:00:00Z'].each do |moment|
        tell(off)
        expect(tell(off.merge(until: moment))).to eq([200, { 'available' => true }])
        expect(record.reload).to have_attributes(voice_off: false, voice_off_until: nil, voice_off_reason: nil)
        expect(offered).to eq([true, true])
      end
    end

    it 'said again changes nothing, and the last one counts' do
      tell(off)
      travel_to(now + 1.minute)
      expect { tell(off) }.not_to(change { kept })
      expect(response).to have_http_status(:ok)

      tell(off.merge(until: '2027-01-21T00:00:00Z', reason: 'paused'))
      expect(record.reload).to have_attributes(voice_off: true, voice_off_until: Time.utc(2027, 1, 21), voice_off_reason: 'paused')
      tell(available)
      expect(offered).to eq([true, true])
      expect { tell(available) }.not_to(change { kept })
    end

    it 'that does not read is refused and changes nothing' do
      tell(off)
      moments = ['', 'tomorrow', '2027-02-01', '2027-02-01T00:00:00', '2027-13-01T00:00:00Z', 1_801_440_000, [next_month]]
      messages = [{}, { contract: 1 }, { available: true }, available.merge(contract: 2), available.merge(contract: '1'),
                  available.merge(available: 'true'), available.merge(available: nil), '', '[]', '"off"', '{"contract":1,"available":']
      (messages + moments.map { |moment| off.merge(until: moment) }).each do |message|
        expect { tell(message) }.not_to(change { kept }, message.inspect)
        expect(response).to have_http_status(:unprocessable_entity), message.inspect
        expect(response.parsed_body).to eq('error' => 'invalid_voice_state', 'message' => I18n.t('inclamo.ai_voice.errors.invalid_voice_state'))
      end
    end
  end

  describe 'who may say so' do
    it "is the bot of the account's connection alone" do
      other_account = create(:account)
      strangers = {
        'an administrator' => admin.access_token.token,
        'another bot of the account' => create(:agent_bot, account: account).access_token.token,
        "another account's connection" => connect_ai_agent(other_account, []).agent_bot.access_token.token,
        'nobody known' => 'nothing', 'no credential' => nil
      }

      strangers.each do |who, credential|
        expect(tell(off, credential: credential).first).to eq(401), who
      end
      put path, params: off, headers: admin.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unauthorized)

      expect(Inclamo::AiConnection.pluck(:voice_off).uniq).to eq([false])
      expect(offered).to eq([true, true])
    end

    it 'is nobody while the AI agent is not connected' do
      record.update!(state: 'disconnected')

      expect(tell(off)).to eq([409, { 'error' => 'not_connected', 'message' => I18n.t('inclamo.ai_voice.errors.not_connected') }])
      expect(record.reload.voice_off).to be(false)
    end

    it 'is not the bot a disconnection removed' do
      former = bot.access_token.token
      stub_ai_removal
      resolve_ai_service_publicly
      Inclamo::Ai::Disconnect.call(account: account)

      expect(tell(off, credential: former).first).to eq(401)
      expect(record.reload.voice_off).to be(false)
    end
  end

  it 'is forgotten when the AI agent is disconnected and connected again' do
    tell(off.except(:until))
    stub_ai_removal
    stub_ai_registration
    resolve_ai_service_publicly
    Inclamo::Ai::Disconnect.call(account: account)
    expect(offered).to eq([false, false])

    Inclamo::Ai::Connect.call(account: account, user: admin, code: ai_code, inbox_ids: [website.id, second_website.id])

    expect(record.reload).to have_attributes(state: 'connected', voice_off: false, voice_off_until: nil, voice_off_reason: nil)
    expect(offered).to eq([true, true])
  end

  describe 'the log' do
    it 'has a line for each change of the state, and none for a message said again' do
      lines = logged_lines

      [off, off, off.merge(until: nil, reason: 'paused'), available, available].each { |message| tell(message) }

      expect(lines).to eq(["[inclamo] voice of account #{account.id} is off until 2027-02-01T00:00:00Z: allowance_used",
                           "[inclamo] voice of account #{account.id} is off until the AI service says otherwise: paused",
                           "[inclamo] voice of account #{account.id} is on"])
    end

    it "has a line for each refused message, also when one of Chatwoot's own checks refused it" do
      foreign = connect_ai_agent(create(:account), []).agent_bot.access_token.token
      lines = logged_lines

      tell(off, credential: admin.access_token.token)
      tell(off, credential: foreign)
      tell(available, credential: 'nothing')
      tell(off.merge(until: 'tomorrow'))
      tell('{"contract":1,"available":')
      tell(off, to: '/api/v1/accounts/0/inclamo/ai/voice')
      record.update!(state: 'disconnected')
      tell(off)

      said = 'off until 2027-02-01T00:00:00Z: allowance_used'
      expect(lines).to eq(["[inclamo] voice message for account #{account.id} refused with 401 unauthorized: #{said}",
                           "[inclamo] voice message for account #{account.id} refused with 401: #{said}",
                           "[inclamo] voice message for account #{account.id} refused with 401: on",
                           "[inclamo] voice message for account #{account.id} refused with 422 invalid_voice_state: it does not read",
                           "[inclamo] voice message for account #{account.id} refused with 422 invalid_voice_state: it does not read",
                           "[inclamo] voice message for account 0 refused with 404: #{said}",
                           "[inclamo] voice message for account #{account.id} refused with 409 not_connected: #{said}"])
      expect(lines.join("\n")).not_to include(bot.access_token.token, admin.access_token.token, foreign)
    end

    it 'has other in the place of a reason that is no short code, and never its text' do
      lines = logged_lines
      parameters = []
      keep = ->(*, payload) { parameters << payload[:params] if payload[:controller] == 'Api::V1::Accounts::Inclamo::AiVoiceController' }
      reasons = ['The shopper anna@example.test paid', "paused\nanother line", 'Paused', 'x' * 51, '', 7, ['paused'], nil]

      ActiveSupport::Notifications.subscribed(keep, 'start_processing.action_controller') do
        reasons.each do |reason|
          expect(tell(off.merge(reason: reason)).last).to include('available' => false, 'reason' => 'other'), reason.inspect
          tell(available)
        end
        tell(off.merge(reason: reasons.first), credential: 'nothing')
      end

      expect(lines.grep(/ is off /).uniq).to eq(["[inclamo] voice of account #{account.id} is off until 2027-02-01T00:00:00Z: other"])
      expect(lines.last).to end_with('refused with 401: off until 2027-02-01T00:00:00Z: other')
      expect(parameters.first).to include('until' => next_month, 'reason' => '[FILTERED]')
      expect((lines + parameters.map(&:to_s)).join("\n")).not_to include('anna@example.test', 'another line', 'x' * 51, bot.access_token.token)
    end
  end
end
