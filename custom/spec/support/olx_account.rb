# frozen_string_literal: true

require Rails.root.join('custom/spec/support/marketplace_conversations')
require Rails.root.join('custom/spec/support/olx_chats')

# An OLX account that is connected, with its chats read, filed and answered as
# they are in use; OLX's answers are stubbed (OlxChats). Every person, number,
# text and token is made up.
RSpec.shared_context 'with a connected OLX account' do
  include_context 'with no marketplace calls counted'
  include_context 'with each listener told once'
  include ActiveJob::TestHelper
  include OlxChats

  let(:now) { Time.utc(2026, 12, 28, 10, 0, 0) }
  let(:account) { create(:account) }
  let(:connection) do
    create(:inclamo_marketplace_connection, :signed_in, :with_inbox, :with_feeds, account: account, started_at: 2.minutes.ago,
                                                                                  credential_expires_at: 1.year.from_now)
  end

  around do |example|
    with_modified_env(INCLAMO_E2E: nil, OLX_UA_CLIENT_ID: '200001', OLX_UA_CLIENT_SECRET: 'olx-secret-for-specs') { example.run }
  end

  before do
    travel_to(now)
    stub_olx_chats
    connection
  end

  # One reading, as the job makes it.
  def poll(shop = connection)
    Inclamo::Marketplaces::Poll.call(shop.id, shop.feeds.ids, Time.current)
    shop.reload
  end

  def poll_after(wait = 1.minute, shop: connection)
    travel(wait)
    poll(shop)
  end

  def conversations
    connection.inbox.conversations.order(:id)
  end

  # The texts of each conversation, in their order.
  def told
    conversations.map { |one| texts(one) }
  end

  def texts(conversation)
    conversation.messages.reorder(:created_at, :id).pluck(:content)
  end

  def chat(name, shop: connection)
    shop.threads.find_by(external_id: name)
  end

  # What OLX says of the access it is asked for: { status:, body: }, or the usual.
  def olx_gives_access(status: 200, body: { access_token: 'olx-access-renewed', refresh_token: 'olx-refresh-renewed', expires_in: 900 })
    stub_request(:post, 'https://www.olx.ua/api/open/oauth/token').to_return(status: status, body: body.to_json)
  end

  # A reply as Chatwoot stores it; `files` are pictures by their names.
  def reply(text, conversation, sender: create(:user, account: account), files: [])
    message = build(:message, account: account, inbox: connection.inbox, conversation: conversation, message_type: :outgoing, content: text,
                              sender: sender)
    files.each do |name|
      attachment = message.attachments.new(account_id: account.id, file_type: :image)
      attachment.file.attach(io: Rails.root.join('spec/assets/avatar.png').open, filename: name, content_type: 'image/png')
    end
    message.tap(&:save!)
  end

  # With what Chatwoot's listeners do about it.
  def leave(message)
    perform_enqueued_jobs(only: EventDispatcherJob) { SendReplyJob.perform_now(message.id) }
    message.reload
  end
end
