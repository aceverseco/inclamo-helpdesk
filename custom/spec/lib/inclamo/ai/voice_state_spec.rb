# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

# What a refusal at the press may write (docs/ai-connector.md §1.5). The
# messages of the AI service, and a press from end to end, are in the request
# specs ai_voice_spec.rb and voice_sessions_spec.rb.
RSpec.describe Inclamo::Ai::VoiceState do
  include AiServiceStubs

  let(:account) { create(:account) }
  let(:now) { Time.utc(2027, 1, 20, 12) }
  let!(:connection) { connect_ai_agent(account, []) }

  before { travel_to(now) }
  after { travel_back }

  # The connection as a press reads it before the AI service is asked.
  def read
    Inclamo::AiConnection.find(connection.id)
  end

  def refuse(record, minutes)
    refusal = Inclamo::Ai::Error::VoiceNotNow.new('the AI service answered 409', reason: 'no_agent', available_at: now + minutes.minutes)
    described_class.refused_press(record, refusal)
  end

  it 'keeps the first refusal of two presses at once, with one line in the log' do
    allow(Rails.logger).to receive(:info).and_call_original
    first = read
    second = read

    refuse(first, 10)
    refuse(second, 40)

    expect(read).to have_attributes(voice_off: true, voice_off_until: now + 10.minutes, voice_off_reason: 'refused')
    expect(Rails.logger).to have_received(:info).with(/\A\[inclamo\] voice of account/).once
  end

  it 'writes over a moment that has passed, as long as nothing else was said' do
    connection.update!(voice_off: true, voice_off_until: Time.utc(2027, 1, 20, 11, 59, 59, 123_456), voice_off_reason: 'allowance_used')

    refuse(read, 10)

    expect(read).to have_attributes(voice_off: true, voice_off_until: now + 10.minutes, voice_off_reason: 'refused')
  end

  it 'leaves alone a connection that ended, or was made again, while the press was under way' do
    earlier = read
    connection.update!(state: 'disconnected')
    refuse(earlier, 10)
    expect(read.voice_off).to be(false)

    connection.update!(state: 'connected', agent_bot: create(:agent_bot, account: account))
    refuse(earlier, 10)
    expect(read.voice_off).to be(false)
  end
end
