# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/monomarket_shop')

# The AI agent's reply to a support request that somebody of the shop answers in
# the cabinet before it leaves (capabilities monomarket-support and
# marketplace-replies). monomarket does not promise the time of a message, so
# what came first is not always told by times.
RSpec.describe Inclamo::Marketplaces::SendService do
  include_context 'with a connected shop on monomarket'
  include AiServiceStubs

  let(:bot) { AgentBot.find(connect_ai_agent(account, [connection.inbox]).agent_bot_id) }
  let(:written) { tickets.sole[:messages] }

  before do
    tickets << ticket('1', messages: [message(1, now - 50)])
    poll
    bot
    # The AI agent has it, as one that begins after the agent was connected.
    conversation.update!(status: :pending)
    asked.clear
  end

  # The texts monomarket got.
  def sent
    asked.select { |one| one[:call] == :send }.map { |one| text_of(one[:body]) }
  end

  # Support asks, a reading files it, and the AI agent writes.
  def answer_to_question(written_at = nil, id: 2)
    written << message(id, written_at)
    poll_after
    reply('Answer of the AI agent', sender: bot)
  end

  def person_answers(written_at = nil, id: 3)
    written << message(id, written_at, sender: 'MERCHANT', text: 'Answer of a person')
  end

  # The reply's job comes, and the reply has to come again.
  def comes_too_early(answer, why)
    case why
    when :calls
      stub_const('Inclamo::Marketplaces::MethodBudget::SHARE', 0)
      leave(answer)
      stub_const('Inclamo::Marketplaces::MethodBudget::SHARE', Rational(4, 5))
    when :turn then Inclamo::Marketplaces::Sending::Turn.take(connection.threads.sole.id) { leave(answer) }
    end
    expect(answer.reload).to have_attributes(status: 'sent', source_id: nil)
  end

  def expect_kept_back(answer)
    expect(leave(answer)).to have_attributes(
      status: 'failed', source_id: nil, external_error: "The shop has already answered on monomarket, so the AI agent's reply was not sent."
    )
    expect(sent).to be_empty
    expect(lines).to include(['outgoing', 'Answer of a person'])
    expect(conversation).to be_open
  end

  describe 'while the reply waits' do
    waits = { calls: "for one of monomarket's calls", turn: 'for its turn in the request', job: 'for its job' }

    [true, false].product([true, false], [true, false], waits.keys).each do |question, answer, filed, why|
      told = [question, answer].map { |dated| dated ? 'with' : 'without' }
      it "#{waits[why]}: a question #{told.first} a time, an answer #{told.last} one, #{filed ? 'filed by a reading' : 'not read yet'}" do
        waiting = answer_to_question((1.minute.from_now if question))
        comes_too_early(waiting, why)
        person_answers((30.seconds.from_now if answer))
        filed ? poll_after(1.minute) : travel(1.minute)

        expect_kept_back(waiting)
      end
    end
  end

  [true, false].each do |filed|
    # It has the time we read it at, and the answer may be written while we do; or
    # monomarket's clock is behind ours.
    it "is kept back by an answer that is older than our reading of the question, #{filed ? 'filed' : 'not read yet'}" do
      waiting = answer_to_question
      person_answers(conversation.messages.incoming.last.created_at - 2.seconds)
      filed ? poll_after(1.minute) : travel(1.minute)

      expect_kept_back(waiting)
    end

    # The second question stands behind the first, and so later than it was written.
    it "is kept back by an answer to the later of two questions, the first of them without a time, #{filed ? 'filed' : 'not read yet'}" do
      written << message(2)
      poll_after
      waiting = answer_to_question(4.minutes.ago + 90.seconds, id: 3)
      person_answers(4.minutes.ago + 100.seconds, id: 4)
      filed ? poll_after(1.minute) : travel(1.minute)

      expect_kept_back(waiting)
    end

    it "is kept back by an answer without a time after the contact was erased, #{filed ? 'filed' : 'not read yet'}" do
      Inclamo::MarketplaceThread.forget!(connection.threads)
      waiting = answer_to_question
      person_answers
      filed ? poll_after(1.minute) : travel(1.minute)

      expect_kept_back(waiting)
    end
  end

  # Then a place says nothing, or something that is not so.
  { 'in no order' => [40, 50, 30], 'in an order that seems to be turned round' => [40, 50] }.each do |order, seconds|
    [true, false].each do |dated|
      it "is kept back by an answer #{dated ? 'with' : 'without'} a time that stands among others #{order}" do
        written.replace(seconds.map { |ago| message(ago, now - ago) })
        waiting = answer_to_question
        person_answers((30.seconds.from_now if dated))
        poll_after(1.minute)

        expect_kept_back(waiting)
      end
    end
  end

  # Nothing tells that they are older than the question, but that they were here.
  describe "what the shop wrote before the AI agent's reply came to be, without a time" do
    it 'keeps nothing back, whether the question has a time or not' do
      person_answers(id: 2)
      poll_after

      [1.minute.from_now, nil].each_with_index do |time, n|
        waiting = answer_to_question(time, id: 3 + n)
        poll_after(1.minute)
        expect(leave(waiting)).to have_attributes(status: 'sent', source_id: "sent-#{n + 1}")
      end
    end

    # Of a long past only the end is shown.
    it 'keeps nothing back either where it was left out of the conversation' do
      past = Array.new(25) { |n| message(n + 20, now - 10.days + n.minutes) }
      [{}, { lastMessage: nil }].each_with_index do |more, n|
        id = "long#{n}"
        tickets << ticket(id, createdAt: (now - 30.days).iso8601, **more,
                              messages: [message(10, sender: 'MERCHANT', text: 'Left out'), *past, message(50, Time.current)])
        poll_after
        expect(lines(id).map(&:last) & ['Left out', 'Text 50']).to eq(['Text 50'])
        waiting = reply('Answer of the AI agent', id, sender: bot)
        poll_after

        expect(leave(waiting)).to have_attributes(status: 'sent', source_id: "sent-#{n + 1}")
      end
    end
  end

  # The request names its last message in short before the pages have it.
  describe 'when a message of the shop is named and not shown yet' do
    def named_as_last(message)
      tickets.sole[:lastMessage] = message.slice(:id, :sender, :text, :createdAt)
    end

    it 'is kept back, whether that message has a time or not' do
      [true, false].each_with_index do |dated, n|
        waiting = answer_to_question(1.minute.from_now, id: 2 + (n * 2))
        named_as_last(message(3 + (n * 2), (Time.current if dated), sender: 'MERCHANT', text: 'Answer of a person'))

        expect(leave(waiting)).to have_attributes(status: 'failed', external_error: start_with('We could not read the dialog on monomarket'))
        tickets.sole.delete(:lastMessage)
      end
      expect(sent).to be_empty
      expect(conversation).to be_open
    end

    it 'leaves when that is a reply of ours' do
      leave(reply('One', sender: bot))
      named_as_last(written.pop)

      expect(leave(reply('Two', sender: bot))).to have_attributes(status: 'sent', source_id: 'sent-2')
      expect(sent).to eq(%w[One Two])
    end

    # That reading cannot file it, and the answer says whose it is.
    it 'leaves when that is a reply of ours, also where a reading saw it named before its answer came' do
      allow_any_instance_of(Inclamo::Marketplaces::Adapters::Monomarket).to receive(:deliver).and_wrap_original do |deliver, *args| # rubocop:disable RSpec/AnyInstance
        deliver.call(*args).tap do
          named_as_last(written.last)
          shown = written.pop
          poll
          written << shown
        end
      end

      %w[One Two].each_with_index do |text, n|
        expect(leave(reply(text, sender: bot))).to have_attributes(status: 'sent', source_id: "sent-#{n + 1}")
        poll_after(16.minutes)
      end
      expect(lines.last(2)).to eq([%w[outgoing One], %w[outgoing Two]])
      expect(conversation).to be_pending
    end

    it 'leaves when the message is of the support, or of nobody monomarket names' do
      [{}, { sender: nil }, { sender: 'ROBOT' }].each_with_index do |more, n|
        named_as_last(message("new#{n}", Time.current, **more))

        expect(leave(reply("Answer #{n}", sender: bot))).to be_sent
      end
      expect(sent.size).to eq(3)
    end
  end
end
