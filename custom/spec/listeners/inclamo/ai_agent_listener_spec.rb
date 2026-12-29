# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

RSpec.describe Inclamo::AiAgentListener do
  include AiServiceStubs

  let(:listener) { described_class.instance }
  let(:account) { create(:account) }
  let!(:agent) { create(:user, account: account, role: :agent) }
  let!(:website) { create(:inbox, account: account, name: 'Website') }
  let!(:record) { connect_ai_agent(account, [website]) }
  let(:bot) { AgentBot.find(record.agent_bot_id) }
  let(:conversation) { create(:conversation, account: account, inbox: website) }

  def message_by(sender, type: :outgoing, private: false, conv: conversation)
    message = create(:message, conversation: conv, account: account, inbox: conv.inbox, message_type: type, sender: sender, private: private, content: 'Text')
    listener.message_created(Events::Base.new('message.created', Time.zone.now, message: message))
    message
  end

  def assign(user, conv: conversation)
    conv.update!(assignee: user)
    listener.assignee_changed(Events::Base.new('assignee.changed', Time.zone.now, conversation: conv.reload))
  end

  # The take-over in the person's own transaction (Custom::Concerns::Message,
  # Custom::Concerns::Conversation) is bypassed here, so these examples show the
  # listener doing the hand-over itself, as it does for writes that skip them.
  before do
    allow_any_instance_of(Message).to receive(:inclamo_take_over_for_person) # rubocop:disable RSpec/AnyInstance
    allow_any_instance_of(Conversation).to receive(:inclamo_open_on_person_assignment) # rubocop:disable RSpec/AnyInstance
  end

  it 'starts a conversation of a connected inbox as pending, handled by the bot' do
    expect(conversation).to have_attributes(status: 'pending', assignee_agent_bot_id: bot.id)
  end

  it "opens a pending conversation on a person's public reply" do
    message_by(agent)

    expect(conversation.reload).to have_attributes(status: 'open', assignee_agent_bot_id: nil)
  end

  it 'opens a pending conversation when a person is assigned' do
    assign(agent)

    expect(conversation.reload).to have_attributes(status: 'open', assignee_id: agent.id)
  end

  it 'leaves the conversation pending on a private note of the team' do
    message_by(agent, private: true)

    expect(conversation.reload.status).to eq('pending')
  end

  it "leaves the conversation pending on the agent's reply, and records when it answered" do
    reply = message_by(bot)

    expect(conversation.reload.status).to eq('pending')
    expect(record.reload.last_reply_at).to be_within(1.second).of(reply.created_at)
  end

  it "leaves the conversation pending on the shopper's message" do
    message_by(conversation.contact, type: :incoming)

    expect(conversation.reload.status).to eq('pending')
  end

  it 'does not touch a conversation of an inbox that is not connected' do
    other = create(:conversation, account: account, inbox: create(:inbox, account: account), status: :pending)

    message_by(agent, conv: other)
    assign(agent, conv: other)

    expect(other.reload.status).to eq('pending')
  end

  it 'does nothing once the account is disconnected' do
    pending = conversation
    record.update!(state: 'disconnected')

    message_by(agent, conv: pending)

    expect(pending.reload.status).to eq('pending')
  end

  it 'stays a fallback: after the take-over in the transaction it hands over nothing a second time' do
    allow_any_instance_of(Message).to receive(:inclamo_take_over_for_person).and_call_original # rubocop:disable RSpec/AnyInstance
    allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original
    message_by(agent)
    message_by(agent)

    expect(conversation.reload.status).to eq('open')
    expect(Rails.configuration.dispatcher).to have_received(:dispatch)
      .with(Events::Types::CONVERSATION_BOT_HANDOFF, anything, hash_including(conversation: conversation)).once
  end

  describe 'a message WhatsApp did not deliver' do
    let(:number) do
      create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false).inbox
    end
    let(:whatsapp) { create(:conversation, account: account, inbox: number) }

    before do
      create(:agent_bot_inbox, inbox: number, agent_bot: bot)
      record.update!(inbox_ids: [website.id, number.id])
      allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original
    end

    def fail_message(message, times: 1)
      message.update!(status: :failed, external_error: '131031: Locked')
      event = Events::Base.new('message.updated', Time.zone.now, message: message, previous_changes: message.previous_changes)
      times.times { listener.message_updated(event) }
    end

    def by(sender, conv: whatsapp, **attributes)
      create(:message, conversation: conv, account: account, inbox: conv.inbox, message_type: :outgoing, sender: sender, **attributes)
    end

    it "opens the agent's conversation for people, once for all of them" do
      by(bot).then { |message| fail_message(message, times: 2) }
      fail_message(by(bot))

      expect(whatsapp.reload).to have_attributes(status: 'open', assignee_agent_bot_id: nil)
      expect(Rails.configuration.dispatcher).to have_received(:dispatch)
        .with(Events::Types::CONVERSATION_BOT_HANDOFF, anything, hash_including(conversation: whatsapp)).once
    end

    # Each of several failed messages has a job of its own, and they may run at once.
    it 'holds the conversation while it is handed over' do
      message = by(bot).tap { |one| one.update!(status: :failed) }
      event = Events::Base.new('message.updated', Time.zone.now, message: message, previous_changes: message.previous_changes)
      read = []
      reader = ->(*, payload) { read << payload[:sql] if payload[:sql].start_with?('SELECT "conversations"') }
      ActiveSupport::Notifications.subscribed(reader, 'sql.active_record') { listener.message_updated(event) }

      expect(read.first).to include('"status" = ').and(end_with('FOR UPDATE'))
      expect(whatsapp.reload.status).to eq('open')
    end

    it 'does not open a conversation the agent has got again when the old message changes' do
      old = by(bot).tap { |message| fail_message(message) }
      whatsapp.reload.update!(status: :pending)
      old.update!(content_attributes: old.content_attributes.merge(translated: true))
      listener.message_updated(Events::Base.new('message.updated', Time.zone.now, message: old, previous_changes: old.previous_changes))

      expect(whatsapp.reload.status).to eq('pending')
    end

    it 'changes nothing for a private note, a message of another sender, one that was delivered, and another channel' do
      other = create(:agent_bot, account: account)
      [by(bot, private: true), by(other), by(nil)].each { |message| fail_message(message) }
      delivered = by(bot).tap { |message| message.update!(status: :delivered) }
      listener.message_updated(Events::Base.new('message.updated', Time.zone.now, message: delivered, previous_changes: delivered.previous_changes))
      fail_message(by(bot, conv: conversation))

      expect([whatsapp, conversation].map { |one| one.reload.status }).to eq(%w[pending pending])
    end

    it "changes nothing in an inbox that is not the agent's" do
      message = by(bot)
      AgentBotInbox.where(inbox: number).delete_all
      record.update!(inbox_ids: [website.id])
      fail_message(message)

      expect(whatsapp.reload.status).to eq('pending')
    end

    # Meta tells it within seconds.
    it 'leaves a conversation closed that the agent has resolved' do
      message = by(bot)
      whatsapp.update!(status: :resolved)
      fail_message(message)

      expect(whatsapp.reload).to be_resolved
    end

    it 'is heard of through the job that carries every change of a message' do
      message = by(bot)
      perform_enqueued_jobs(only: EventDispatcherJob) { message.update!(status: :failed, external_error: '131031: Locked') }

      expect(whatsapp.reload.status).to eq('open')
    end
  end

  # external-channels, shown on TikTok Shop's inbox.
  describe 'a message an external channel did not deliver' do
    let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
    let(:shop_inbox) { connection.inbox }
    let(:buyers) { create(:conversation, account: account, inbox: shop_inbox) }

    before do
      create(:agent_bot_inbox, inbox: shop_inbox, agent_bot: bot)
      record.update!(inbox_ids: [website.id, shop_inbox.id])
      allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original
    end

    def refuse(message)
      message.update!(status: :failed, external_error: 'TikTok Shop refused the reply')
      changed(message)
    end

    def changed(message)
      listener.message_updated(Events::Base.new('message.updated', Time.zone.now, message: message, previous_changes: message.previous_changes))
    end

    def by(sender, conv: buyers, **attributes)
      create(:message, conversation: conv, account: account, inbox: conv.inbox, message_type: :outgoing, sender: sender, **attributes)
    end

    def hand_overs
      have_received(:dispatch).with(Events::Types::CONVERSATION_BOT_HANDOFF, anything, hash_including(conversation: buyers))
    end

    it "opens the agent's conversation for the team, and the message keeps its reason" do
      message = by(bot)
      refuse(message)

      expect(buyers.reload).to have_attributes(status: 'open', assignee_agent_bot_id: nil)
      expect(message.reload).to have_attributes(status: 'failed', external_error: 'TikTok Shop refused the reply')
      expect(Rails.configuration.dispatcher).to hand_overs.once
    end

    it 'hands over once for two messages of one answer' do
      first = by(bot)
      second = by(bot)
      [first, second].each { |message| refuse(message) }

      expect(buyers.reload.status).to eq('open')
      expect(Rails.configuration.dispatcher).to hand_overs.once
    end

    # A marketplace may tell it minutes after the agent has resolved.
    it 'opens a conversation the agent has resolved meanwhile, once, and counts the wait from then' do
      messages = Array.new(2) { by(bot) }
      by(nil, content_attributes: { automation_rule_id: 1 })
      buyers.update!(status: :resolved, waiting_since: nil)
      messages.each { |message| refuse(message) }

      expect(buyers.reload).to have_attributes(status: 'open', assignee_agent_bot_id: nil, waiting_since: be_present)
      expect(Rails.configuration.dispatcher).to hand_overs.once
    end

    it 'leaves a resolved conversation closed when somebody has written since' do
      message = by(bot)
      since = [create(:message, conversation: buyers, account: account, inbox: shop_inbox, message_type: :incoming, sender: buyers.contact),
               by(agent), by(nil, content_attributes: { external_echo: true })]
      since.each do |one|
        Message.where(id: since).where.not(id: one.id).update_all(private: true)
        one.update_columns(private: false)
        buyers.reload.update!(status: :resolved)
        message.update!(status: :sent)
        refuse(message)
        expect(buyers.reload).to be_resolved
      end
    end

    # As a request of `who` closes it.
    def resolved_by(who)
      Current.user = who
      buyers.reload.update!(status: :resolved)
    ensure
      Current.reset
    end

    it 'opens one the agent has closed itself, also where a person had it long before' do
      message = by(bot)
      buyers.update!(assignee: agent)
      resolved_by(agent)
      buyers.reload.update!(status: :pending)
      resolved_by(bot)
      refuse(message)

      expect(buyers.reload.status).to eq('open')
      expect(buyers.additional_attributes).to include('inclamo_resolved_by' => 'AgentBot')
    end

    describe 'after a person has closed the conversation' do
      it 'leaves it closed when that person had taken it' do
        message = by(bot)
        buyers.update!(status: :open, assignee: agent)
        resolved_by(agent)
        refuse(message)

        expect(buyers.reload).to be_resolved
        expect(Rails.configuration.dispatcher).not_to hand_overs
      end

      it 'leaves it closed also when nobody had it, or when it was closed by itself in the hands of a person' do
        message = by(bot)
        resolved_by(agent)
        refuse(message)
        expect(buyers.reload).to be_resolved

        buyers.update!(status: :open, assignee: agent)
        buyers.update!(status: :resolved)
        message.update!(status: :sent)
        refuse(message)
        expect(buyers.reload).to be_resolved
      end

      it 'leaves it closed when the next reply of the agent fails' do
        first, second = Array.new(2) { by(bot) }
        resolved_by(bot)
        refuse(first)
        expect(buyers.reload.status).to eq('open')

        resolved_by(agent)
        refuse(second)
        expect(buyers.reload).to be_resolved
        expect(Rails.configuration.dispatcher).to hand_overs.once
      end

      it 'leaves the conversation of a blocked customer closed' do
        message = by(bot)
        buyers.mute!
        refuse(message)

        expect(buyers.reload).to be_resolved
      end
    end

    it 'writes down who closed a conversation in the inbox of an external channel only' do
      [buyers, conversation].each do |one|
        Current.user = agent
        one.update!(status: :resolved)
        Current.reset
      end

      expect(buyers.reload.additional_attributes).to include('inclamo_resolved_by' => 'User')
      expect(conversation.reload.additional_attributes).not_to have_key('inclamo_resolved_by')
      buyers.update!(status: :open)
      buyers.update!(status: :resolved)
      expect(buyers.reload.additional_attributes).not_to have_key('inclamo_resolved_by')
    end

    it "changes nothing for a private note, a person's message and a message of another bot" do
      [by(bot, private: true), by(agent), by(create(:agent_bot, account: account)), by(nil)].each { |message| refuse(message) }

      expect(buyers.reload.status).to eq('pending')
      expect(Rails.configuration.dispatcher).not_to hand_overs
    end

    it 'leaves a conversation the team already has as it is' do
      buyers.update!(status: :open, assignee: agent)
      refuse(by(bot))
      refuse(by(agent))

      expect(buyers.reload).to have_attributes(status: 'open', assignee_id: agent.id)
      expect(Rails.configuration.dispatcher).not_to hand_overs
    end

    it 'does not open a conversation the agent has got again when the old message changes' do
      old = by(bot).tap { |message| refuse(message) }
      buyers.reload.update!(status: :pending)
      old.update!(content_attributes: old.content_attributes.merge(translated: true))
      changed(old)

      expect(buyers.reload.status).to eq('pending')
    end

    it "changes nothing in an inbox that is not the agent's, and in a plain API inbox of the agent" do
      plain = create(:channel_api, account: account).inbox
      create(:agent_bot_inbox, inbox: plain, agent_bot: bot)
      record.update!(inbox_ids: [website.id, plain.id])
      message = by(bot)
      AgentBotInbox.where(inbox: shop_inbox).delete_all
      refuse(message)
      ordinary = create(:conversation, account: account, inbox: plain, status: :pending)
      refuse(by(bot, conv: ordinary))

      expect([buyers, ordinary].map { |one| one.reload.status }).to eq(%w[pending pending])
    end
  end

  # agent-inbox-selection, design D7: whether the inbox is the agent's is
  # read from its bot link, once for the event.
  it 'asks for the bot links of the inboxes once on the path of an event' do
    message = create(:message, conversation: conversation, account: account, inbox: website, message_type: :outgoing, sender: bot, content: 'Text')
    event = Events::Base.new('message.created', Time.zone.now, message: message)
    links = 0
    counter = ->(*, payload) { links += 1 if payload[:sql].include?('agent_bot_inboxes') }

    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { listener.message_created(event) }

    expect(links).to eq(1)
  end

  it 'stops handing over in an inbox removed from the agent, at once' do
    record.update!(inbox_ids: [])

    message_by(agent)

    expect(conversation.reload.status).to eq('pending')
  end

  it 'is one of the listeners of Chatwoot dispatcher' do
    expect(AsyncDispatcher.new.listeners).to include(described_class.instance)
  end
end
