# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/marketplace_conversations')

# What was written before the shop was connected, or while it was not: it is
# shown where a buyer goes on with it, and nothing follows from it.
RSpec.describe Inclamo::Marketplaces::Filing do
  include ActiveJob::TestHelper
  include AiServiceStubs

  include_context 'with dialogs filed'

  # The shop was connected a day ago.
  def write_past
    market.write('101:7', 'Do you ship?', at: 3.days.ago)
    market.write('101:7', 'We do.', author: :shop, at: 3.days.ago + 1.hour)
    market.write('101:7', 'Order 5 was paid.', author: :system, at: 2.days.ago)
  end

  it 'has an empty inbox after a shop with old dialogs is read' do
    write_past
    shop

    expect(events_of { poll }).to be_empty

    expect(Conversation.where(inbox: inbox)).to be_empty
    expect(Contact.where(account: account)).to be_empty
    expect(Inclamo::MarketplaceMessageKey.count).to eq(0)
  end

  it 'begins the conversation with the dialog as it was, seen and quiet', :aggregate_failures do
    connect_ai_agent(account, [inbox])
    inbox.update!(greeting_enabled: true, greeting_message: 'Hello from the shop', working_hours_enabled: true, out_of_office_message: 'We are out')
    create(:inbox_member, inbox: inbox, user: create(:user, account: account))
    write_past
    poll
    market.write('101:7', 'And abroad?', at: 30.seconds.from_now)

    told = events_of { poll_again }

    expect(shown).to eq([['incoming', 'Do you ship?'], ['outgoing', 'We do.'], ['activity', 'Order 5 was paid.'], ['incoming', 'And abroad?']])
    expect(lines.map(&:created_at)).to eq([3.days.ago, 3.days.ago + 1.hour, 2.days.ago].map { |time| time - 1.minute } + [30.seconds.ago])
    expect(lines.second).to have_attributes(status: 'delivered', sender: nil, source_id: 'm2', content_type: 'text',
                                            content_attributes: { 'external_echo' => true, 'inclamo_written_on' => 'Test Market' })
    expect(lines.first).to have_attributes(sender: conversation.contact, processed_message_content: 'Do you ship?', content_attributes: {})
    expect(conversation).to have_attributes(created_at: 30.seconds.ago, waiting_since: 30.seconds.ago, last_activity_at: Time.current,
                                            status: 'pending')
    expect(conversation.unread_incoming_messages.map(&:content)).to eq(['And abroad?'])
    expect(told.tally).to include('conversation.created' => 1, 'message.created' => 1, 'contact.created' => 1)
    expect(turns.call.pluck(:content)).to eq(['And abroad?'])
  end

  it 'greets a new buyer once, and says once that somebody wrote' do
    agent = create(:user, account: account)
    create(:inbox_member, inbox: inbox, user: agent)
    agent.notification_settings.find_by(account_id: account.id).update!(selected_email_flags: [], selected_push_flags: [:push_conversation_creation])
    inbox.update!(greeting_enabled: true, greeting_message: 'Hello from the shop')
    market.write('101:7', 'Long ago', at: 3.days.ago)
    3.times { |n| market.write('101:7', "New #{n}", at: (30 - n).seconds.ago) }

    perform_enqueued_jobs(except: SendReplyJob) { poll }

    expect(shown.tally).to include(['template', 'Hello from the shop'] => 1)
    expect(lines.count(&:incoming?)).to eq(4)
    expect(agent.notifications.where(primary_actor: conversation).pluck(:notification_type)).to eq(['conversation_creation'])
  end

  it 'takes a message of the two minutes before the connection for a new one' do
    shop.update!(started_at: 2.minutes.ago)
    market.write('101:7', 'Too early', at: 3.minutes.ago)
    market.write('101:7', 'A minute before', at: 1.minute.ago)

    told = events_of { poll }

    expect(shown).to eq([['incoming', 'Too early'], ['incoming', 'A minute before']])
    expect(told.count('message.created')).to eq(1)
    expect(conversation.created_at).to eq(1.minute.ago)
  end

  it 'shows the last twenty messages of the past, and never takes the others for new' do
    25.times { |n| market.write('101:7', "Past #{n}", at: 3.days.ago + n.minutes) }
    market.write('101:7', 'New')

    poll

    expect(shown.map(&:last)).to eq((5..24).map { |n| "Past #{n}" } + ['New'])
    expect(dialog('101:7').message_keys.group(:kind).count).to eq('received' => 21, 'skipped' => 5)
    conversation.destroy!
    market.write('101:7', 'Newer', at: 30.seconds.from_now)
    poll_again
    expect(shown.map(&:last)).to eq(['Newer'])
    expect(shop.reload.problem).to be_nil
  end

  it 'names a file of the past in a line, and does not copy it' do
    file = Inclamo::Marketplaces::Values::RemoteFile.new(name: 'red.png', content_type: 'image/png', size: 5, ref: 'red')
    market.write('101:7', 'This one', files: [file], at: 3.days.ago)
    market.write('101:7', nil, files: [file], at: 2.days.ago)
    market.write('101:7', 'New')

    poll

    expect(shown.map(&:last)).to eq(["This one\n[File \"red.png\". See it on Test Market.]", '[File "red.png". See it on Test Market.]', 'New'])
    expect(calls(:file)).to be_empty
  end

  # There every order has a dialog from its first minute.
  context 'when only the buyer opens a conversation' do
    let(:written_at) { 20.minutes.ago }

    before do
      test_market.buyer_opens = true
      shop
      market.write('101:7', 'Your order is packed.', author: :shop, at: written_at)
    end

    it 'has nothing while the shop alone writes' do
      expect(events_of { poll }).to be_empty
      market.write('101:7', 'It is on its way.', author: :shop)
      expect(events_of { poll_again }).to be_empty

      expect(Conversation.where(inbox: inbox)).to be_empty
      expect(Contact.where(account: account)).to be_empty
      expect(shop.reload.problem).to be_nil
    end

    it 'begins with what the shop wrote, at its own time and seen, once the buyer answers' do
      connect_ai_agent(account, [inbox])
      at = written_at
      poll
      market.write('101:7', 'Thank you! When?', at: 30.seconds.from_now)

      told = events_of { poll_again }

      expect(shown).to eq([['outgoing', 'Your order is packed.'], ['incoming', 'Thank you! When?']])
      expect(lines.first).to have_attributes(created_at: at, status: 'delivered', sender: nil)
      expect(lines.last.created_at).to eq(30.seconds.ago)
      expect(told.tally).to include('conversation.created' => 1, 'message.created' => 1)
      expect(conversation.unread_incoming_messages.map(&:content)).to eq(['Thank you! When?'])
      # Somebody of the shop is in the dialog already.
      expect(conversation).to be_open
      expect(turns.call).to be_empty
    end
  end

  it 'brings in quietly what was written while the shop was disconnected, once the buyer goes on' do
    market.write('101:7', 'Before')
    poll
    shop.disconnect!
    travel(1.day)
    30.times { |n| market.write('101:7', "Meanwhile #{n}", at: 2.hours.ago + n.minutes) }
    shop.feeds.delete_all
    shop.update!(status: 'connected', credentials: { 'token' => 'another-key' }, started_at: Time.current, connected_at: Time.current)
    shop.make_feeds_due!
    expect { poll }.not_to change(Message, :count)

    market.write('101:7', 'After', at: 30.seconds.from_now)
    told = events_of { poll_again }

    expect(shown.map(&:last)).to eq(['Before', *Array.new(30) { |n| "Meanwhile #{n}" }, 'After'])
    expect(told.count('message.created')).to eq(1)
    expect(conversation.last_activity_at).to eq(Time.current)
  end

  # Reports count an answer from the cabinet by the platform's times, whichever
  # event of the hand-over is saved first.
  describe 'the time of an answer in reports' do
    def reported(name)
      ReportingEvent.where(conversation_id: conversation.id, name: name).pluck(:value)
    end

    def with_events(&)
      perform_enqueued_jobs(only: EventDispatcherJob, &)
    end

    it 'is that of the platform for a conversation the shop answered before we read it' do
      connect_ai_agent(account, [inbox])
      market.write('101:7', 'In stock?', at: 50.seconds.ago)
      market.write('101:7', 'Yes', author: :shop, at: 30.seconds.ago)

      with_events { poll }

      expect(reported('first_response')).to eq([20])
    end

    [true, false].each do |before|
      it "is that of the platform when the hand-over's events are saved #{before ? 'before' : 'after'} it" do
        connect_ai_agent(account, [inbox])
        market.write('101:7', 'In stock?', at: 50.seconds.ago)
        with_events { poll }
        market.write('101:7', 'Yes', author: :shop, at: 30.seconds.ago)
        market.write('101:7', 'And the red one?', at: 20.seconds.ago)
        poll_again
        market.write('101:7', 'Also', author: :shop, at: 45.seconds.ago)
        jobs = ActiveJob::Base.queue_adapter.enqueued_jobs.select { |job| job['job_class'] == 'EventDispatcherJob' }
        handed_over = jobs.partition { |job| job['arguments'].first['value'].to_s.start_with?('conversation') }
        (before ? handed_over : handed_over.reverse).flatten.each { |job| ActiveJob::Base.execute(job) }
        ActiveJob::Base.queue_adapter.enqueued_jobs.clear
        poll_again
        with_events { nil }
        told = ActiveJob::Base.queue_adapter.enqueued_jobs.select { |job| job['job_class'] == 'EventDispatcherJob' }
        told.each { |job| ActiveJob::Base.execute(job) }

        expect(ReportingEvent.where(name: 'conversation_bot_handoff', conversation_id: conversation.id).count).to eq(1)
        expect(reported('first_response')).to eq([20])
        expect(reported('reply_time')).to eq([35])
      end
    end
  end
end
