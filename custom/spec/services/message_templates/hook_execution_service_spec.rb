# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

# The unavailable message of a website chat and the AI agent: nobody is told that
# nobody is here while the agent holds the conversation, and whoever waits when it
# goes to the team is.
RSpec.describe MessageTemplates::HookExecutionService do
  include ActiveJob::TestHelper
  include AiServiceStubs

  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account, channel: build(:channel_widget, account: account)) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, status: :pending) }
  let(:unavailable) { 'We answer Monday to Friday.' }

  before do
    inbox.update!(working_hours_enabled: true, out_of_office_message: unavailable)
    inbox.working_hours.find_each { |day| day.update!(closed_all_day: true) }
  end

  def customer_writes(content)
    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: content)
  end

  def sent
    conversation.messages.template.pluck(:content)
  end

  it 'is sent in an inbox the AI agent does not answer in' do
    connect_ai_agent(account, [create(:inbox, account: account)])

    customer_writes('Do you ship to Canada?')

    expect(sent).to eq([unavailable])
  end

  it 'is sent again once the AI agent is disconnected' do
    connect_ai_agent(account, [inbox]).update!(state: 'disconnected')

    customer_writes('Do you ship to Canada?')

    expect(sent).to eq([unavailable])
  end

  it 'is Chatwoot\'s own in the other channels the AI agent answers in' do
    whatsapp = create(:channel_whatsapp, account: account, sync_templates: false, validate_provider_config: false).inbox
    whatsapp.update!(working_hours_enabled: true, out_of_office_message: unavailable)
    whatsapp.working_hours.find_each { |day| day.update!(closed_all_day: true) }
    connect_ai_agent(account, [inbox, whatsapp])
    asked = create(:conversation, account: account, inbox: whatsapp, status: :pending)

    create(:message, account: account, inbox: whatsapp, conversation: asked, message_type: :incoming)

    expect(asked.messages.template.pluck(:content)).to eq([unavailable])
    asked.messages.template.delete_all
    asked.bot_handoff!
    expect(asked.messages.template).to be_empty
  end

  describe 'when the AI agent works' do
    let!(:connection) { connect_ai_agent(account, [inbox]) }

    # As a new inbox has it, and without the visitor's address.
    before do
      inbox.update!(enable_email_collect: true)
      conversation.contact.update!(email: nil)
    end

    after { Current.reset }

    # The agent, or a person, answers in the chat.
    def answer(sender = connection.agent_bot, **more)
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, sender: sender, **more)
    end

    # As the AI service asks for it (Api::V1::Accounts::ConversationsController#toggle_status).
    def hand_over
      Current.user = connection.agent_bot
      Conversation.find(conversation.id).bot_handoff!
      Current.user = nil
    end

    # The delivery of a message that the AI service does not take, in a job of its own.
    def fail_to_deliver(message)
      allow(SafeFetch).to receive(:fetch).and_raise(SafeFetch::HttpError.new('503 Service Unavailable'))
      payload = Message.find(message.id).webhook_data.merge(event: 'message_created')
      Webhooks::Trigger.execute('https://ai.example.com/webhooks/conn-1', payload, :agent_bot_webhook)
    end

    def unavailable_messages
      sent.count(unavailable)
    end

    it 'is not sent, and comes with the hand-over, once a day' do
      customer_writes('Do you ship to Canada?')
      customer_writes('Can I talk to a person?')
      expect(unavailable_messages).to eq(0)

      hand_over
      expect([conversation.reload.status, sent.last, unavailable_messages]).to eq(['open', unavailable, 1])

      customer_writes('Is anybody there?')
      conversation.reload.pending!
      customer_writes('Hello?')
      hand_over
      expect(unavailable_messages).to eq(1)
    end

    it 'comes with the hand-over in the middle of the chat too' do
      customer_writes('Do you ship to Canada?')
      answer
      customer_writes('Can I talk to a person?')

      hand_over
      expect([sent.last, unavailable_messages]).to eq([unavailable, 1])
    end

    it 'comes when the AI service goes down after the agent\'s answer' do
      customer_writes('Do you ship to Canada?')
      answer
      asked = customer_writes('And how long does it take?')
      expect(unavailable_messages).to eq(0)

      fail_to_deliver(asked)
      expect([conversation.reload.status, sent.last, unavailable_messages]).to eq(['open', unavailable, 1])
      customer_writes('Is anybody there?')
      expect(unavailable_messages).to eq(1)
    end

    it 'comes when a rule gives the conversation to somebody' do
      customer_writes('Can I talk to a person?')

      Conversation.find(conversation.id).update!(assignee: create(:user, account: account))
      expect([conversation.reload.status, unavailable_messages]).to eq(['open', 1])
    end

    it 'comes once however many of the customer\'s messages the AI service did not take' do
      asked = [customer_writes('Hello?'), customer_writes('Do you ship to Canada?')]

      asked.each { |message| fail_to_deliver(message) }
      expect(unavailable_messages).to eq(1)
    end

    it 'comes once also when the delivery fails before Chatwoot has decided on the message' do
      allow(SafeFetch).to receive(:fetch).and_raise(SafeFetch::HttpError.new('503 Service Unavailable'))
      perform_enqueued_jobs { customer_writes('Hello?') }

      expect([conversation.reload.status, unavailable_messages]).to eq(['open', 1])
    end

    it 'comes beside the greeting that the same message brought, with the names it was written with, and not again under another name' do
      inbox.update!(greeting_enabled: true, greeting_message: 'Hello, {{contact.name}}!', out_of_office_message: 'Until Monday, {{contact.name}}.')
      conversation.contact.update!(name: 'Sam')
      customer_writes('Hello?')
      expect(sent.first).to eq('Hello, Sam!')

      hand_over
      expect(sent.last).to eq('Until Monday, Sam.')
      conversation.contact.update!(name: 'Alex')
      conversation.reload.pending!
      hand_over
      expect(sent.last).to eq('Until Monday, Sam.')
    end

    it 'does not come when a person or the agent has answered the customer\'s latest message' do
      [create(:user, account: account), connection.agent_bot].each do |answering|
        conversation.pending!
        asked = customer_writes('Do you ship to Canada?')
        answer(answering)
        fail_to_deliver(asked)
        hand_over
      end

      expect([conversation.reload.status, unavailable_messages]).to eq(['open', 0])
    end

    it 'comes after a note for the team, which the customer does not see' do
      customer_writes('Can I talk to a person?')
      answer(private: true)

      hand_over
      expect(unavailable_messages).to eq(1)
    end

    it 'does not come when a person of the team takes the conversation' do
      customer_writes('Can I talk to a person?')

      Current.user = create(:user, account: account)
      Conversation.find(conversation.id).toggle_status
      expect([conversation.reload.status, unavailable_messages]).to eq(['open', 0])
    end

    it 'comes when a person of the team disconnects the agent' do
      resolve_ai_service_publicly
      stub_ai_removal
      customer_writes('Can I talk to a person?')

      Current.user = create(:user, account: account)
      Inclamo::Ai::Disconnect.call(account: account)
      expect([conversation.reload.status, unavailable_messages]).to eq(['open', 1])
    end

    it 'does not come within the business hours, nor where the team wrote none' do
      [{ working_hours_enabled: false }, { working_hours_enabled: true, out_of_office_message: nil }].each do |changes|
        inbox.update!(changes)
        conversation.pending!
        customer_writes('Hello?')
        hand_over
      end

      expect(sent.size).to eq(2) # The request for an e-mail.
    end

    it 'does not come to a customer who wrote days ago' do
      customer_writes('Thank you!')

      travel_to(25.hours.from_now) { hand_over }
      expect(unavailable_messages).to eq(0)
    end

    it 'comes once around midnight, and the next day again' do
      evening = Time.current.end_of_day - 5.minutes
      travel_to(evening) do
        customer_writes('Hello?')
        hand_over
      end
      travel_to(evening + 10.minutes) do
        conversation.reload.pending!
        hand_over
        expect(unavailable_messages).to eq(1)

        conversation.reload.pending!
        customer_writes('Good morning?')
        hand_over
        expect(unavailable_messages).to eq(2)
      end
    end

    it 'is Chatwoot\'s own while the connection is failing, and does not come again with the hand-over' do
      connection.update!(state: 'failing')

      asked = customer_writes('Hello?')
      expect(sent.first).to eq(unavailable)
      fail_to_deliver(asked)
      expect([conversation.reload.status, unavailable_messages]).to eq(['open', 1])
    end

    it 'is decided on with the conversation locked, whether or not the service takes the messages' do
      locks = []
      noted = ->(*, query) { locks << query[:sql] if query[:sql].match?(/SELECT "conversations"."status" .* FOR UPDATE/) }

      %w[connected failing].each do |state|
        connection.update!(state: state)
        ActiveSupport::Notifications.subscribed(noted, 'sql.active_record') { customer_writes('Hello?') }
      end
      expect(locks.size).to eq(2)
    end

    it 'is Chatwoot\'s own in a conversation the team holds' do
      inbox.update!(enable_email_collect: false)
      customer_writes('Do you ship to Canada?')
      answer
      hand_over
      customer_writes('Can I talk to a person?')
      expect(unavailable_messages).to eq(0)

      travel_to(6.minutes.from_now) { customer_writes('Is anybody there?') }
      expect(unavailable_messages).to eq(1)
    end
  end
end
