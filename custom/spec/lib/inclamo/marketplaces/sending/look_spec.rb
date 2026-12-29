# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/marketplace_conversations')

# Before a reply of the AI agent leaves, the dialog is read once more, and the
# AI agent stops where the shop has answered; whatever keeps its reply back
# gives the conversation to the team (capability marketplace-replies).
RSpec.describe Inclamo::Marketplaces::Sending::Look do
  include AiServiceStubs

  include_context 'with a dialog to answer'

  let(:errors) { Inclamo::Marketplaces::Error }
  let(:bot) { AgentBot.find(connect_ai_agent(account, [inbox]).agent_bot_id) }

  # The conversation is with the AI agent, as after a buyer's first message.
  before do
    bot
    conversation.update!(status: :pending)
  end

  def answer(text = 'Yes, it is', **)
    reply(text, sender: bot, **)
  end

  it 'reads the dialog once, and sends the reply when the shop said nothing' do
    message = leave(answer)

    expect(calls.map(&:first)).to eq(%i[read deliver])
    expect(message).to have_attributes(status: 'sent', source_id: 'm2')
    expect(conversation.reload).to be_pending
  end

  it 'does not send it when the shop has answered on the platform meanwhile' do
    message = answer
    market.write('101:7', 'It is sold', author: :shop)

    leave(message)

    expect(arrived).to be_empty
    expect(message).to have_attributes(status: 'failed', external_error: start_with('The shop has already answered on Test Market'))
    expect(keys_of(message)).to be_empty
    expect(shown.map(&:last)).to include('It is sold')
    expect(conversation.reload).to be_open
  end

  it 'does not send it either when that answer was read by the shop\'s own reading a moment earlier' do
    message = answer
    market.write('101:7', 'It is sold', author: :shop)
    poll
    conversation.reload.update!(status: :pending)

    expect(leave(message)).to have_attributes(status: 'failed', external_error: start_with('The shop has already answered'))
  end

  it 'takes an answer in the second of the question for an answer' do
    message = answer
    market.write('101:7', 'It is sold', author: :shop, at: conversation.messages.incoming.last.created_at.floor)

    expect(leave(message)).to be_failed
  end

  it 'does not stop for what the shop wrote before the question, or before the reply came to be' do
    market.write('101:7', 'We are open', author: :shop, at: asked_at - 5.seconds)
    expect(leave(answer('Yes'))).to be_sent

    market.write('101:7', 'It is sold', author: :shop)
    poll
    conversation.reload.update!(status: :pending)
    expect(leave(answer('As my colleague says'))).to be_sent
  end

  it 'does not stop for an automatic text of the platform, or its notice' do
    message = answer
    market.write('101:7', 'We shall answer soon', author: :automatic)
    market.write('101:7', 'The order was paid', author: :system)

    expect(leave(message)).to be_sent
  end

  it 'does not stop for what cannot be read: it may be no answer' do
    message = answer
    market.write('101:7', nil, author: :system, unreadable: true)

    expect(leave(message)).to be_sent
  end

  it 'does not send it when what cannot be read is of the shop: it is not known what was answered' do
    message = answer
    market.write('101:7', nil, author: :shop, unreadable: true)

    expect(leave(message)).to have_attributes(status: 'failed', external_error: start_with('We could not read the dialog on Test Market'))
    expect(conversation.reload).to be_open
  end

  it 'does not stop for one of the shop that could not be read and was passed over before' do
    market.write('101:7', nil, author: :shop, unreadable: true)
    4.times do
      travel(16.minutes)
      poll
    end
    expect(shown.last).to eq(['activity', '[One message could not be read. See it on Test Market.]'])

    conversation.reload.update!(status: :pending)
    expect(leave(answer)).to be_sent
  end

  # Its time is only a place among the others: here before the question.
  describe 'what the shop wrote at a time the platform does not tell' do
    def undated(text = 'It is sold')
      market.write('101:7', text, author: :shop, at: asked_at - 5.minutes, undated: true)
    end

    it 'stops it, unless that was here before the reply' do
      undated('We are open')
      poll
      conversation.reload.update!(status: :pending)
      expect(leave(answer('One'))).to be_sent

      message = answer('Two')
      undated
      expect(leave(message)).to have_attributes(status: 'failed', external_error: start_with('The shop has already answered'))
    end

    it 'stops it while that is still tried to be filed, and not where it was left out or gone before' do
      allow(Inclamo::Marketplaces::Filing).to receive(:call).and_return(false)
      key = thread.message_keys.create!(kind: 'received', external_id: undated)
      refused = answer
      expect(leave(refused)).to have_attributes(status: 'failed', external_error: start_with('The shop has already answered'))

      %w[past gone].each do |reason|
        key.update!(kind: 'skipped', reason: reason)
        expect(leave(answer(reason))).to be_sent
      end
      # It was not known yet when that one was written.
      key.update!(created_at: refused.created_at + 1.second)
      expect(retry!(refused)).to be_failed
    end
  end

  it 'stops for whoever a message says is of the shop, also where the platform does not say it' do
    told = Class.new(Inclamo::Marketplaces::Values::RemoteMessage) { define_method(:from_shop?) { author_id == 'colleague' } }
    stub_const('Inclamo::Marketplaces::Values::RemoteMessage', told)
    message = answer
    market.write('101:7', 'We shall ask', author: :platform, author_id: 'operator')
    expect(leave(message)).to be_sent

    message = answer('And another')
    market.write('101:7', 'It is sold', author: :platform, author_id: 'colleague')
    expect(leave(message)).to have_attributes(status: 'failed', external_error: start_with('The shop has already answered'))
  end

  it 'does not stop for an answer from before the buyer was erased' do
    message = answer
    market.write('101:7', 'It is sold', author: :shop)
    travel(1.second)
    thread.message_keys.create!(kind: 'skipped', reason: Inclamo::MarketplaceThread::ERASED)

    expect(leave(message)).to be_sent
    expect(shown.map(&:last)).not_to include('It is sold')
  end

  it 'files a new message of the buyer, which gets a turn of its own, and sends the reply' do
    message = answer
    market.write('101:7', 'And in blue?')

    leave(message)

    expect(message).to be_sent
    expect(arrived).to eq(['Yes, it is'])
    expect(shown.map(&:last)).to include('And in blue?')
    expect(turns.call.pluck(:content)).to include('And in blue?')
    expect(conversation.reload).to be_pending
  end

  describe 'our own replies in the dialog' do
    before { sending.names = :none }

    it 'are no answer from outside: neither a person\'s nor the AI agent\'s of before' do
      leave(reply('A person here'))
      conversation.reload.update!(status: :pending)
      expect(leave(answer('One'))).to be_sent
      expect(leave(answer('Two'))).to be_sent

      expect(arrived).to eq(['A person here', 'One', 'Two'])
      expect(shown.size).to eq(4)
    end

    it 'are none either while nobody knows whether they arrived' do
      sending.turns << lost
      first = leave(answer('One'))
      expect(keys_of(first)).to eq([[1, 'pending', 1]])

      expect(leave(answer('Two'))).to be_sent
      expect(first.reload).to have_attributes(status: 'sent', source_id: 'm2')
    end

    it 'are none when a person wrote after the AI agent and was faster' do
      message = answer
      travel(31.seconds)
      person = reply('A person here')
      2.times { leave(person) }
      conversation.reload.update!(status: :pending)

      expect(leave(message)).to be_sent
      expect(arrived).to eq(['A person here', 'Yes, it is'])
    end

    it 'are none when the rest of a reply is sent again' do
      rules_of_the_market(split: true, text_limit: 20)
      sending.turns.push(nil, errors::Refused.new)
      message = leave(answer('First sentence. Second sentence.'))
      expect(message).to be_failed
      expect(conversation.reload).to be_open

      expect(retry!(message)).to be_sent
      expect(arrived).to eq(['First sentence.', 'Second sentence.'])
    end
  end

  # What may have left is looked for before anything else is decided.
  describe 'a reply nobody answered for' do
    def uncertain(turn = lost)
      market.failures[[:read, '101:7']] = nil
      sending.turns << turn
      message = leave(answer)
      market.failures[[:read, '101:7']] = errors::Unavailable.new
      settle(message)
      market.failures.clear
      message
    end

    it 'is found at Retry, also while something else keeps the dialog from being filed' do
      message = uncertain
      allow(Inclamo::Marketplaces::Filing).to receive(:call).and_return(:more)

      expect(retry!(message)).to have_attributes(status: 'sent', external_error: nil, source_id: 'm2')
      expect(arrived.size).to eq(1)
    end

    it 'does not leave again while the dialog cannot be filed' do
      message = uncertain(errors::Timeout.new)
      allow(Inclamo::Marketplaces::Filing).to receive(:call).and_return(:more)
      expect(retry!(message)).to have_attributes(status: 'failed', external_error: start_with('We could not check'))
      expect(arrived).to be_empty

      allow(Inclamo::Marketplaces::Filing).to receive(:call).and_call_original
      expect(retry!(message)).to be_sent
    end

    it 'is not said not to have been sent when the dialog cannot be read again' do
      message = uncertain
      { errors::Unavailable => '', errors::Unauthorized => 'The shop is not connected.',
        errors::Throttled => 'Test Market asks us to slow down. Wait a minute.' }.each do |error, cause|
        market.failures[[:read, '101:7']] = error.new

        expect(retry!(message)).to have_attributes(status: 'failed', external_error: start_with(cause).and(include('We could not check whether')))
        shop.reload.update!(status: 'connected')
      end
      expect(arrived.size).to eq(1)
    end

    it 'does not leave again when it may be there in other words' do
      sending.shows = ->(text) { "#{text} :)" }

      expect(retry!(uncertain)).to have_attributes(status: 'failed', external_error: start_with('We could not check'))
      expect(arrived.size).to eq(1)
    end
  end

  it 'says that the rest was not sent when the shop answers between two parts' do
    rules_of_the_market(split: true, text_limit: 20)
    sending.turns.push(nil, errors::Refused.new)
    message = leave(answer('First sentence. Second sentence.'))
    market.write('101:7', 'It is sold', author: :shop)

    expect(retry!(message).external_error).to eq("The shop has already answered on Test Market, so the rest of the AI agent's reply was not sent.")
  end

  describe 'when the dialog cannot be read' do
    {
      [:Unavailable, []] => 'We could not read the dialog on Test Market',
      [:Timeout, []] => 'We could not read the dialog',
      [:NotFound, []] => 'We could not read the dialog',
      [:Throttled, []] => 'Test Market asks us to slow down',
      [:Unauthorized, []] => 'The shop is not connected'
    }.each do |(name, words), sentence|
      it "does not send the reply and gives the conversation to the team after #{name}" do
        market.failures[[:read, '101:7']] = errors.const_get(name).new(*words)

        message = leave(answer)

        expect(arrived).to be_empty
        expect(message).to have_attributes(status: 'failed', external_error: start_with(sentence))
        expect(keys_of(message)).to be_empty
        expect(conversation.reload).to be_open
      end
    end

    it 'does not send it when the platform does not show all there is' do
      market.short = true

      expect(leave(answer).external_error).to start_with('We could not read the dialog')
      expect(arrived).to be_empty
    end

    it 'sends it when a reply of ours before it is all that is not shown' do
      market.short = 1
      leave(reply('A person here'))
      conversation.reload.update!(status: :pending)
      expect(leave(answer)).to be_sent

      market.short = 3
      expect(leave(answer('Another')).external_error).to start_with('We could not read the dialog')
    end

    it 'does not send it when what is new cannot be filed, or the shop is stopped' do
      allow(Inclamo::Marketplaces::Filing).to receive(:call).and_raise(ActiveRecord::Deadlocked)
      expect(leave(answer).external_error).to start_with('We could not read the dialog')
      allow(Inclamo::Marketplaces::Filing).to receive(:call).and_return(nil)
      expect(leave(answer).external_error).to start_with('The shop is not connected')
      expect(arrived).to be_empty
    end
  end

  describe 'a failed reply' do
    it 'gives the conversation to the team when the platform refuses it' do
      sending.turns << errors::Refused.new(nil, reason: 'Not this word')

      expect(leave(answer)).to be_failed
      expect(conversation.reload).to be_open
    end

    it 'is told to the AI service with its state, as on any other channel' do
      sending.turns << errors::Refused.new(nil, reason: 'Not this word')
      message = leave(answer)

      told = ai_calls.select { |call| call[:event] == 'message_updated' && call[:id] == message.id }
      expect(told.size).to eq(1)
    end

    it 'gives it to the team when the rules leave nothing of it' do
      expect(leave(answer('https://shop.example/1'))).to be_failed
      expect(conversation.reload).to be_open
    end

    it 'gives it to the team when it turns out minutes later that it did not arrive' do
      sending.turns << errors::Timeout.new
      message = leave(answer)
      expect(conversation.reload).to be_pending

      expect(settle(message)).to be_failed
      expect(conversation.reload).to be_open
    end

    it 'gives it to the team also when the AI agent has resolved the conversation meanwhile' do
      sending.turns << errors::Timeout.new
      message = leave(answer)
      conversation.update!(status: :resolved)

      expect(settle(message)).to be_failed
      expect(conversation.reload).to be_open
    end

    it 'gives it to the team when the platform blocks it later' do
      sending.turns << { state: :waiting }
      message = leave(answer)
      market.mend('m2', delivery: :blocked, reason: 'Advertising')

      expect(settle(message)).to be_failed
      expect(conversation.reload).to be_open
    end

    it 'opens one that a person has closed when the platform blocks what that person saw as sent' do
      sending.turns << { state: :waiting }
      message = leave(answer)
      conversation.update!(status: :resolved, assignee: person)
      market.mend('m2', delivery: :blocked, reason: 'Advertising')

      expect(settle(message)).to be_failed
      expect(conversation.reload).to have_attributes(status: 'open', assignee: person)
    end

    it 'leaves it with the person who has taken it meanwhile' do
      sending.turns << errors::Timeout.new
      message = leave(answer)
      conversation.update!(status: :open, assignee: person)

      expect { settle(message) }.not_to(change { conversation.reload.attributes.slice('status', 'assignee_id') })
      expect(message).to be_failed
    end
  end

  it 'does not read the dialog for an automatic text' do
    message = Message.create!(account: account, inbox: inbox, conversation: conversation, message_type: :template, content: 'Hello')

    expect(leave(message)).to be_sent
    expect(calls(:read)).to be_empty
  end
end
