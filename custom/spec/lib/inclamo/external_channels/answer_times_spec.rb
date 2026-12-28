# frozen_string_literal: true

require 'rails_helper'

# Reports of answers that were written on the platform and read here later.
RSpec.describe Inclamo::ExternalChannels::AnswerTimes do
  let(:shop) { create(:inclamo_marketplace_connection, :with_inbox) }
  let(:inbox) { shop.inbox }
  let(:conversation) { create(:conversation, account: inbox.account, inbox: inbox, created_at: 60.seconds.ago) }
  let(:listener) { ReportingEventListener.instance }

  before { freeze_time }

  # From the platform nobody of ours writes: only the buyer is a sender.
  def write(type, ago, sender: (conversation.contact if type == :incoming), **more)
    message = create(:message, account: inbox.account, inbox: inbox, conversation: conversation, message_type: type,
                               created_at: ago.seconds.ago, **more)
    message.update_columns(sender_type: sender&.class&.name, sender_id: sender&.id)
    message.reload
  end

  def answer(ago)
    write(:outgoing, ago, content_attributes: { external_echo: true })
  end

  def report(message, waiting_since: message.created_at - 5.seconds)
    ReportingEvent.where(conversation_id: conversation.id, name: %w[first_response reply_time]).delete_all
    event = ->(name, **data) { Events::Base.new(name, Time.current, message: message, **data) }
    listener.first_reply_created(event.call('first.reply.created'))
    listener.reply_created(event.call('reply.created', waiting_since: waiting_since))
    ReportingEvent.where(conversation_id: conversation.id, name: %w[first_response reply_time]).order(:id).pluck(:name, :value)
  end

  # The hand-over is of the moment we read, long after the answer.
  def handed_over
    ReportingEvent.create!(name: 'conversation_bot_handoff', value: 60, account_id: inbox.account_id, inbox_id: inbox.id,
                           conversation_id: conversation.id, event_start_time: 60.seconds.ago, event_end_time: Time.current)
  end

  it "count from the buyer's last message before them, whatever was opened or handed over since" do
    write(:incoming, 60)
    write(:incoming, 50)
    message = answer(30)
    write(:incoming, 10)
    handed_over

    expect(report(message)).to eq([['first_response', 20.0], ['reply_time', 20.0]])
    expect(ReportingEvent.find_by(name: 'first_response')).to have_attributes(event_start_time: 50.seconds.ago, event_end_time: 30.seconds.ago,
                                                                              inbox_id: inbox.id, account_id: inbox.account_id)
  end

  it 'are none where nobody waited' do
    message = answer(30)
    expect(report(message, waiting_since: nil)).to eq([['first_response', 0.0]])

    write(:incoming, 59)
    write(:outgoing, 55, content_attributes: { external_echo: true })
    expect(report(message).to_h['first_response']).to eq(0.0)
  end

  it 'do not take an automatic text for an answer' do
    write(:incoming, 50)
    write(:outgoing, 49)
    write(:template, 48)

    expect(report(answer(30)).to_h['first_response']).to eq(20.0)
  end

  it "count in the inbox's working hours" do
    inbox.update!(working_hours_enabled: true)
    inbox.working_hours.find_each { |day| day.update!(open_all_day: true, closed_all_day: false) }
    write(:incoming, 50)
    report(answer(30))

    expect(ReportingEvent.find_by(name: 'first_response').value_in_business_hours).to eq(20.0)
  end

  describe 'and the conversations the AI agent resolved' do
    def resolved_by_the_ai_agent
      conversation.resolved!
      listener.conversation_resolved(Events::Base.new('conversation.resolved', Time.current, conversation: conversation))
      ReportingEvent.where(conversation_id: conversation.id, name: 'conversation_bot_resolved').count
    end

    before { create(:agent_bot_inbox, inbox: inbox, agent_bot: create(:agent_bot, account: inbox.account)) }

    it 'are not those the shop answered on the platform' do
      write(:incoming, 50)
      answer(30)

      expect(resolved_by_the_ai_agent).to eq(0)
      expect(ReportingEvent.where(conversation_id: conversation.id, name: 'conversation_resolved').count).to eq(1)
    end

    it 'are those it answered alone, also under a past the shop answered' do
      answer(2.days.to_i)
      write(:incoming, 50)
      write(:outgoing, 40, sender: AgentBot.last)

      expect(resolved_by_the_ai_agent).to eq(1)
    end
  end

  it "leave Chatwoot's own count to TikTok Shop, which tells of an answer at once" do
    of_tiktok = create(:channel_api, account: inbox.account).inbox
    allow(Inclamo::TiktokShop::Mapping).to receive(:tiktok_inbox?) { |one| one.id == of_tiktok.id }
    conversation.update_columns(inbox_id: of_tiktok.id, created_at: 9.minutes.ago)
    conversation.reload
    message = create(:message, account: inbox.account, inbox: of_tiktok, conversation: conversation, message_type: :outgoing,
                               content_attributes: { external_echo: true })
    create(:message, account: inbox.account, inbox: of_tiktok, conversation: conversation, message_type: :incoming, created_at: 1.minute.ago)

    expect(Inclamo::ExternalChannels.for(of_tiktok).platform).to eq('tiktok_shop')
    expect(report(message, waiting_since: 9.minutes.ago)).to eq([['first_response', 540.0], ['reply_time', 540.0]])
  end

  it "leave Chatwoot's own count to a teammate's reply and to every other inbox" do
    write(:incoming, 50)
    teammate = write(:outgoing, 30, sender: create(:user, account: inbox.account))
    expect(report(teammate, waiting_since: 45.seconds.ago)).to eq([['first_response', 30.0], ['reply_time', 15.0]])

    message = answer(30)
    shop.destroy!
    expect(report(message.reload, waiting_since: 45.seconds.ago)).to eq([['first_response', 30.0], ['reply_time', 15.0]])
  end
end
