# frozen_string_literal: true

require Rails.root.join('custom/spec/support/marketplace_reading')

# Wherever a spec had the code prepared again, each listener is there twice, and
# everything would seem to happen twice.
RSpec.shared_context 'with each listener told once' do
  before do
    Rails.configuration.dispatcher.then { |all| [all.sync_dispatcher, all.async_dispatcher] }.each do |dispatcher|
      dispatcher.send(:local_registrations).clear
      dispatcher.load_listeners
    end
  end
end

# A shop on the test marketplace whose dialogs are read and filed as they are in
# use. Dialog '101:7' is the one most examples write in. Every person, number
# and file is made up.
RSpec.shared_context 'with dialogs filed' do
  include_context 'with a connected test shop'
  include_context 'with each listener told once'

  let(:account) { shop.account }
  let(:inbox) { shop.inbox }
  # A turn of the AI agent is a call to its service for a buyer's message while
  # the conversation is Pending.
  let(:turns) do
    lambda do
      written = ai_calls.select { |call| call.values_at(:event, :message_type) == %w[message_created incoming] }
      written.select { |call| call.dig(:conversation, :status) == 'pending' }
    end
  end

  before { travel_to(Time.utc(2026, 12, 28, 10, 0, 0)) }

  # The next reading, a minute later.
  def poll_again
    travel(1.minute)
    poll
  end

  def conversation(id = '101:7')
    dialog(id)&.conversation
  end

  # [type, text] of what a dialog's conversation shows, in its order.
  def shown(id = '101:7')
    lines(id).map { |message| [message.message_type, message.content] }
  end

  def lines(id = '101:7')
    Message.unscoped.where(conversation_id: conversation(id).id).order(:created_at, :id).to_a
  end

  # What the AI agent's service would be called with.
  def ai_calls
    calls = ActiveJob::Base.queue_adapter.enqueued_jobs.select { |job| job['job_class'] == 'AgentBots::WebhookJob' }
    calls.map { |job| ActiveJob::Arguments.deserialize(job['arguments']).second.with_indifferent_access }
  end

  # The events Chatwoot tells its listeners, by name.
  def events_of
    told = []
    allow(Rails.configuration.dispatcher).to receive(:dispatch).and_wrap_original do |original, name, *rest, **data|
      told << name
      original.call(name, *rest, **data)
    end
    yield
    told
  end
end
