# frozen_string_literal: true

require Rails.root.join('custom/spec/support/marketplace_conversations')
require Rails.root.join('custom/spec/support/monomarket_requests')

# A shop on monomarket that is connected, with its support requests read, filed
# and answered as they are in use; monomarket's answers are stubbed
# (MonomarketRequests). Every name, number, text and key is made up.
RSpec.shared_context 'with a connected shop on monomarket' do
  include_context 'with no marketplace calls counted'
  include_context 'with each listener told once'
  include ActiveJob::TestHelper
  include MonomarketRequests

  let(:now) { Time.utc(2026, 12, 28, 10, 0, 0) }
  let(:account) { create(:account) }
  let(:connection) do
    create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, account: account, platform: 'monomarket', started_at: 2.minutes.ago)
  end

  around do |example|
    with_modified_env(INCLAMO_E2E: nil, INCLAMO_MARKETPLACE_MONOMARKET_URL: MonomarketRequests::ADDRESS) { example.run }
  end

  before do
    travel_to(now)
    stub_monomarket
    connection
  end

  # One reading, as the job makes it.
  def poll
    Inclamo::Marketplaces::Poll.call(connection.id, connection.feeds.ids, Time.current)
    connection.reload
  end

  def poll_after(wait = 2.minutes)
    travel(wait)
    poll
  end

  def conversation(id = '1')
    connection.threads.find_by(external_id: id)&.conversation
  end

  # What stands in a conversation: [kind, text], in its order.
  def lines(id = '1')
    conversation(id).messages.reorder(:created_at, :id).map { |line| [line.message_type, line.content] }
  end

  # A reply as Chatwoot stores it; `files` are contents by their names.
  def reply(text, id = '1', files: {}, sender: create(:user, account: account))
    message = build(:message, account: account, inbox: connection.inbox, conversation: conversation(id), message_type: :outgoing, content: text,
                              sender: sender)
    files.each do |name, content|
      attachment = message.attachments.new(account_id: account.id, file_type: :file)
      attachment.file.attach(io: StringIO.new(content), filename: name)
    end
    message.tap(&:save!)
  end

  # What Chatwoot's request for Retry does before it queues the job.
  def press_retry(message)
    Inclamo::ExternalChannels.reply_written!(message)
    message.with_lock { Messages::StatusUpdateService.new(message, 'sent').perform }
  end

  def leave(message)
    perform_enqueued_jobs(only: EventDispatcherJob) { SendReplyJob.perform_now(message.id) }
    message.reload
  end
end
