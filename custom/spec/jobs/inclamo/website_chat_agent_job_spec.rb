# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/site_pages')
require Rails.root.join('custom/spec/support/ai_service_stubs')

# The AI agent of an account of a website goes on in the chat that was made anew
# (docs/app-website-account.md, section 10, part 3). Nothing here presses
# anything but what an administrator does with an inbox.
RSpec.describe Inclamo::WebsiteChatAgentJob do
  include ActiveJob::TestHelper
  include SitePages
  include AiServiceStubs

  let(:account) { account_with_site }
  let(:chat) { account.inboxes.find_by!(channel_type: 'Channel::WebWidget') }
  let(:connection) { connect_ai_agent(account, [chat]) }
  let(:told) { [] }

  before do
    resolve_ai_service_publicly
    stub_ai_inbox_change(told: told)
    connection
    look
  end

  # What the worker does of it, its repeats included.
  def look
    perform_enqueued_jobs(only: described_class) while enqueued_jobs.any? { |job| job['job_class'] == described_class.name }
  end

  def website_chat(name = 'New chat', account: self.account)
    create(:inbox, account: account, name: name)
  end

  def in_chats
    connection.reload.answering_inbox_ids
  end

  def waiting?(inbox)
    create(:conversation, account: inbox.account, inbox: inbox.reload).status == 'pending'
  end

  describe 'the only chat made anew' do
    it 'has the agent, when the old one was deleted first' do
      chat.destroy!
      look
      expect([in_chats, told]).to eq([[], []])

      made = website_chat
      look

      expect([in_chats, told]).to eq([[made.id], [[made.id]]])
      expect(waiting?(made)).to be(true)
      expect(connection.reload).to have_attributes(connected_inbox_ids: [made.id], inbox_change_error: nil)
    end

    it 'has the agent, when the new one was made first' do
      made = website_chat
      look
      expect([in_chats, told]).to eq([[chat.id], []])
      expect(waiting?(made)).to be(false)

      chat.destroy!
      look

      expect([in_chats, told]).to eq([[made.id], [[made.id]]])
    end

    it 'has the agent, when it is done in the dashboard, and keeps the other inboxes of the agent' do
      email = create(:inbox, :with_email, account: account)
      create(:agent_bot_inbox, inbox: email, agent_bot: connection.agent_bot)
      connection.update!(inbox_ids: [chat.id, email.id])

      perform_enqueued_jobs do
        DeleteObjectJob.perform_later(chat)
        website_chat
      end

      made = account.inboxes.find_by!(name: 'New chat')
      expect(Inbox.exists?(chat.id)).to be(false)
      expect([in_chats, told]).to eq([[email.id, made.id], [[email.id, made.id]]])
    end
  end

  it 'gives the agent every chat without another bot, once it stands in none' do
    first = website_chat('First')
    taken = website_chat('With another bot')
    create(:agent_bot_inbox, inbox: taken, agent_bot: create(:agent_bot, account: account))
    look

    chat.destroy!
    look

    expect([in_chats, told]).to eq([[first.id], [[first.id]]])
    expect(taken.reload.agent_bot).not_to eq(connection.agent_bot)
  end

  it 'leaves a second chat to the team while the agent stands in one' do
    second = website_chat
    look
    second.destroy!
    look

    expect([in_chats, told]).to eq([[chat.id], []])
  end

  it 'leaves the agent out where a person took it out, until a chat is made' do
    second = website_chat
    look
    Inclamo::Ai::ChangeInboxes.call(account: account, user: nil, inbox_ids: [])
    told.clear
    second.destroy!
    look
    expect([in_chats, told]).to eq([[], []])

    made = website_chat
    look
    expect([in_chats, told]).to eq([[chat.id, made.id], [[chat.id, made.id]]])
  end

  describe 'an AI service that' do
    before do
      chat.destroy!
      look
    end

    it 'refuses is asked once, and the chat is the team\'s' do
      allow(Rails.logger).to receive(:warn).and_call_original
      stub_ai_inbox_change(status: 422, body: { error: 'plan_limit', message: 'One inbox on this plan.' }, told: told)

      made = website_chat
      look

      expect([in_chats, told]).to eq([[], [[made.id]]])
      expect(waiting?(made)).to be(false)
      expect(connection.reload).to have_attributes(state: 'connected', inbox_change_error: nil)
      expect(Rails.logger).to have_received(:warn)
        .with("[inclamo] the AI agent of account #{account.id} was not given its website chats: Inclamo::Ai::Error::Refused").once
    end

    it 'does not answer is asked again' do
      # Each list that is not answered is asked back once (docs/ai-connector.md, 1.4).
      stub_ai_inbox_change(status: [503, 503, 204], told: told)

      made = website_chat
      look

      expect([in_chats, told]).to eq([[made.id], [[made.id], [], [made.id]]])
    end

    it 'never answers is asked five times, a minute apart' do
      stub_ai_inbox_change(status: 503, told: told)
      allow(Rails.logger).to receive(:warn).and_call_original

      website_chat
      perform_enqueued_jobs(only: described_class)
      expect(described_class).to have_been_enqueued.at(be_within(15.seconds).of(1.minute.from_now)).once
      look

      expect(told.count(&:any?)).to eq(5)
      expect(in_chats).to be_empty
      expect(Rails.logger).to have_received(:warn).with(/was not given its website chats: Inclamo::Ai::Error::NotAnswered/).once
    end
  end

  it 'waits for a change of the connection that is under way' do
    chat.destroy!
    look
    made = website_chat
    allow(Inclamo::Ai).to receive(:with_account_lock).and_invoke(->(*) { raise Inclamo::Ai::Error::Busy }, ->(*, &change) { change.call })

    look

    expect(in_chats).to eq([made.id])
  end

  it 'does nothing for an account without a connection or that is gone' do
    described_class.perform_now(account_with_site.id)
    described_class.perform_now(account.id + 1_000_000)

    expect(told).to be_empty
  end

  it 'looks after no account but one of a website, and after no other inbox' do
    store = create(:account)
    other = website_chat(account: store)
    connect_ai_agent(store, [other])
    email = create(:inbox, :with_email, account: account)
    clear_enqueued_jobs

    website_chat(account: store)
    other.destroy!
    email.destroy!
    create(:inbox, :with_email, account: account)

    expect(described_class).not_to have_been_enqueued
  end
end
