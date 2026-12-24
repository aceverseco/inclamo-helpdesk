# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

# The inbox's unavailable message and the AI agent: nobody is told that nobody
# is here while the agent holds the conversation.
RSpec.describe MessageTemplates::HookExecutionService do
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
end
