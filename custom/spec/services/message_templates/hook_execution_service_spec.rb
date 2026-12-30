# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

# The unavailable message of a website chat and the AI agent: nobody is told that
# nobody is here while the agent holds the conversation.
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

  it 'waits while the AI agent holds the conversation, and is sent once the team has it' do
    connect_ai_agent(account, [inbox])

    customer_writes('Do you ship to Canada?')
    expect(sent).to be_empty

    conversation.open!
    customer_writes('I would like a person to look at this.')
    expect(sent).to eq([unavailable])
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
  end

  describe 'when the AI service does not take what the customer wrote' do
    let!(:connection) { connect_ai_agent(account, [inbox]) }

    before { allow(SafeFetch).to receive(:fetch).and_raise(SafeFetch::HttpError.new('503 Service Unavailable')) }

    # The delivery Chatwoot makes of a message, in a job of its own.
    def deliver(message)
      payload = Message.find(message.id).webhook_data.merge(event: 'message_created')
      Webhooks::Trigger.execute('https://ai.example.com/webhooks/conn-1', payload, :agent_bot_webhook)
    end

    it 'is sent with the hand-over, once' do
      first = customer_writes('Hello?')
      second = customer_writes('Do you ship to Canada?')
      expect(sent).to be_empty

      [first, second].each { |message| deliver(message) }
      expect([conversation.reload.status, sent]).to eq(['open', [unavailable]])

      customer_writes('Is anybody there?')
      expect(sent).to eq([unavailable])
    end

    it 'is sent once also when the delivery fails before Chatwoot has decided on it' do
      perform_enqueued_jobs { customer_writes('Hello?') }

      expect([conversation.reload.status, sent]).to eq(['open', [unavailable]])
    end

    it 'is sent beside the greeting and the request for an email that the same message brought' do
      inbox.update!(greeting_enabled: true, greeting_message: 'Hello, {{contact.name}}!', enable_email_collect: true,
                    out_of_office_message: 'Until Monday, {{contact.name}}.')
      conversation.contact.update!(name: 'Sam', email: nil)
      message = customer_writes('Hello?')
      expect(sent.size).to eq(3)

      deliver(message)
      expect(sent.drop(3)).to eq(['Until Monday, Sam.'])
    end

    it 'is Chatwoot\'s own from the first message on while the connection is failing, and is not sent again with the hand-over' do
      connection.update!(state: 'failing')

      message = customer_writes('Hello?')
      expect(sent).to eq([unavailable])

      deliver(message)
      expect([conversation.reload.status, sent]).to eq(['open', [unavailable]])
    end

    it 'is not sent twice when the customer writes again before the last attempt at the first message' do
      first = customer_writes('Hello?')
      connection.update!(state: 'failing')
      customer_writes('Is anybody there?')
      expect(sent).to eq([unavailable])

      deliver(first)
      expect(sent).to eq([unavailable])
    end

    it 'is not sent when a person or the agent has answered meanwhile' do
      asked = [create(:user, account: account), connection.agent_bot].map do |answering|
        chat = create(:conversation, account: account, inbox: inbox, status: :pending)
        message = create(:message, account: account, inbox: inbox, conversation: chat, message_type: :incoming)
        create(:message, account: account, inbox: inbox, conversation: chat, message_type: :outgoing, sender: answering)
        message
      end
      asked.each { |message| deliver(message) }

      expect(asked.map { |message| message.conversation.reload.status }).to eq(%w[open open])
      expect(inbox.messages.template).to be_empty
    end

    it 'is not sent within the business hours' do
      inbox.update!(working_hours_enabled: false)

      deliver(customer_writes('Hello?'))

      expect([conversation.reload.status, sent]).to eq(['open', []])
    end
  end
end
