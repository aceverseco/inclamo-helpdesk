# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/marketplace_conversations')
require Rails.root.join('custom/spec/support/stop_anywhere')

# Wherever the process stops while a dialog is filed, the next reading comes to
# the same: every message there once, in its order, and the conversation with
# whom it belongs to.
RSpec.describe Inclamo::Marketplaces::Filing do
  include AiServiceStubs
  include StopAnywhere

  include_context 'with dialogs filed'

  let(:traced) do
    parts = { described_class => :call, described_class::Files => :copy, described_class::Keys => :filed!, described_class::Past => :write,
              described_class::Place => :open, described_class::OtherSide => :contact_inbox! }
    parts.flat_map { |part, one| methods_beside(part, one) }
  end
  let(:expected) do
    { '101:1' => ['Long ago', 'New', '[File "gone.png" could not be copied. See it on Test Market.]'],
      '101:2' => ['Was there', '[One message could not be read. See it on Test Market.]', 'Answered', 'And then'] }
  end

  before do
    connect_ai_agent(account, [inbox])
    allow(test_market).to receive(:requests_per_minute).and_return(1_000_000)
    market.write('101:2', 'Was there', at: 2.minutes.ago)
    poll
    travel(1.minute)
    gone = Inclamo::Marketplaces::Values::RemoteFile.new(name: 'gone.png', content_type: 'image/png', size: 4, ref: 'gone')
    market.write('101:1', 'Long ago', at: 3.days.ago)
    market.write('101:1', 'New', at: 30.seconds.ago)
    market.write('101:1', nil, files: [gone], at: 25.seconds.ago)
    market.write('101:2', nil, author: :system, unreadable: true, at: 40.seconds.ago)
    market.write('101:2', 'Answered', author: :shop, at: 20.seconds.ago)
    market.write('101:2', 'And then', at: 10.seconds.ago)
    # The last try of the message that cannot be read.
    dialog('101:2').message_keys.create!(kind: 'received', external_id: 'm5', attempts: 2, updated_at: 10.minutes.ago)
  end

  def read_once
    Redis::Alfred.delete("inclamo:marketplace:poll:#{shop.id}")
    poll(due_at: 1.minute.from_now)
  end

  # Chatwoot tells the others of a message after it is saved. Nothing of ours
  # runs in between, so the stops of the examples below are never there.
  describe 'between what is saved and what Chatwoot tells of it' do
    # What the listeners are told through is away once, or the process stops.
    def fail_once(model, method, error)
      allow_any_instance_of(model).to receive(method).and_wrap_original do |original| # rubocop:disable RSpec/AnyInstance
        next original.call if error.nil? || !yield(original.receiver)

        error.tap { error = nil }.then { |one| raise one, 'away' }
      end
    end

    def stopped_reading
      read_once
    rescue StopAnywhere::Killed
      nil
    end

    before do
      conversation('101:2').resolved!
      ActiveJob::Base.queue_adapter.enqueued_jobs.clear
    end

    [StopAnywhere::Killed, RedisClient::CannotConnectError].each do |error|
      it "has each message told of once and the conversation taken up again all the same (#{error.name.demodulize})" do
        market.write('101:3', 'Hello', at: 9.seconds.ago)
        market.write('101:3', 'Anybody?', at: 8.seconds.ago)
        market.write('101:3', 'Well?', at: 7.seconds.ago)
        fail_once(Message, :reopen_conversation, error) { |message| message.content == 'Anybody?' }

        told = events_of do
          stopped_reading
          expect(lines('101:3').map(&:content)).to eq(['Hello', 'Anybody?', 'Well?'])
          expect(turns.call.count { |turn| turn[:content] == 'Anybody?' }).to eq(0)
          travel(1.minute) { read_once }
        end

        expect(turns.call.pluck(:content) & ['Hello', 'Anybody?', 'Well?']).to eq(['Hello', 'Anybody?', 'Well?'])
        expect(turns.call.pluck(:content).tally.values_at('Hello', 'Anybody?', 'Well?')).to eq([1, 1, 1])
        expect(told.tally).to include('conversation.created' => 2)
        expect(lines('101:3').size).to eq(3)
      end

      it "takes a resolved conversation up again that nobody was told of (#{error.name.demodulize})" do
        market.write('101:4', 'One', at: 20.seconds.ago)
        read_once
        conversation('101:4').resolved!
        travel(10.seconds)
        market.write('101:4', 'Two', at: 5.seconds.ago)
        fail_once(Message, :reopen_conversation, error) { |message| message.content == 'Two' }
        stopped_reading
        expect(conversation('101:4')).to be_resolved

        travel(1.minute) { read_once }

        expect(conversation('101:4')).to be_pending
        expect(turns.call.count { |turn| turn[:content] == 'Two' }).to eq(1)
        expect(shop.threads.waiting).to be_empty
      end

      it "tells of a new conversation, and of the message that began it (#{error.name.demodulize})" do
        market.write('101:5', 'Hello', at: 9.seconds.ago)
        fail_once(Conversation, :notify_conversation_creation, error) { |one| one.id == dialog('101:5').conversation_id }

        told = events_of do
          stopped_reading
          travel(1.minute) { read_once }
        end

        expect(told.count('conversation.created')).to eq(2)
        expect(turns.call.count { |turn| turn[:content] == 'Hello' }).to eq(1)
        expect(dialog('101:5')).not_to be_untold
      end
    end

    it 'leaves the telling to a worker that is at it right now, and what is new to the next reading' do
      market.write('101:5', 'Hello')
      read_once
      key = dialog('101:5').message_keys.sole
      key.update_columns(untold: true, updated_at: 5.seconds.ago)
      messages = market.reading('101:5', 1.day.ago).messages

      told = events_of { expect(described_class.call(dialog('101:5'), messages: messages, buyer: nil)).to eq(:more) }
      expect([told, key.reload.untold?]).to eq([[], true])

      travel(6.seconds)
      told = events_of { expect(described_class.call(dialog('101:5'), messages: messages, buyer: nil)).to be(true) }
      expect([told.count('message.created'), key.reload.untold?]).to eq([1, false])
    end

    it 'gives up what can never be told after three tries, so that what the buyer writes next comes in' do
      market.write('101:5', 'One', at: 9.seconds.ago)
      read_once
      conversation('101:5').resolved!
      # Chatwoot refuses to open a conversation with an attribute as long as this.
      conversation('101:5').update_columns(custom_attributes: { note: 'x' * 2000 })
      market.write('101:5', 'Two')
      logged = []
      allow(Rails.logger).to receive(:warn) { |line| logged << line }

      read_once
      market.write('101:5', 'Three', at: 1.second.from_now)
      tried = [61, 301].map do |seconds|
        travel(seconds.seconds)
        read_once
        lines('101:5').map(&:content)
      end

      expect(tried).to eq([%w[One Two], %w[One Two Three]])
      expect(logged.grep(/nobody was told/).sole).to include('ActiveRecord::RecordInvalid').and(satisfy { |line| line.exclude?('Two') })
      expect(dialog('101:5').message_keys.find_by(external_id: lines('101:5').second.source_id)).not_to be_untold
    end

    it 'tells nobody of what was deleted meanwhile' do
      market.write('101:5', 'Hello')
      read_once
      dialog('101:5').update_columns(untold: true, updated_at: 1.minute.ago)
      dialog('101:5').message_keys.update_all(untold: true, updated_at: 1.minute.ago)
      conversation('101:5').destroy!

      told = events_of { expect(described_class.call(dialog('101:5'), messages: [], buyer: nil)).to be(true) }

      expect(told).to be_empty
      expect([dialog('101:5').untold?, *dialog('101:5').message_keys.pluck(:untold)]).to all(be(false))
    end
  end

  parts = 3
  parts.times do |part|
    it "loses nothing and doubles nothing wherever it stops, part #{part + 1}" do
      steps = nil
      in_a_world_of_its_own { steps = up_to { read_once } }
      stops = stops(steps, last: false)
      expect(stops.size).to be > 90

      stops.each_slice(parts).filter_map { |slice| slice[part] }.each do |stop|
        in_a_world_of_its_own do
          up_to(stop) { read_once }
          travel(1.minute) { read_once }

          expect(expected.keys.index_with { |id| lines(id).map(&:content) }).to eq(expected), "stopped before #{steps[stop - 1]}, step #{stop}"
          expect([conversation('101:1').status, conversation('101:2').status]).to eq(%w[pending open])
          expect(shop.threads.waiting).to be_empty
        end
      end
    end
  end
end
