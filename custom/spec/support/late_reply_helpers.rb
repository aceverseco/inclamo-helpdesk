# frozen_string_literal: true

# A shopper of a Page's inbox who wrote some time ago, and what is sent to
# Meta. Nothing here asks Meta.
module LateReplyHelpers
  ACCOUNTS = 'INCLAMO_META_HUMAN_AGENT_ACCOUNTS'
  TAG = { messaging_type: 'MESSAGE_TAG', tag: 'HUMAN_AGENT' }.freeze

  def approving(*accounts, &)
    with_modified_env(ACCOUNTS => accounts.map { |account| account.respond_to?(:id) ? account.id : account }.join(','), &)
  end

  def create_page_inbox_for(account)
    allow(Facebook::Messenger::Subscriptions).to receive(:subscribe).and_return(true)
    create(:inbox, account: account, channel: create(:channel_facebook_page, account: account))
  end

  # A conversation whose shopper last wrote at that time, or never.
  def create_chat(inbox, wrote_at: nil, network: :messenger, contact_inbox: nil)
    contact_inbox ||= create(:contact_inbox, contact: create(:contact, account: inbox.account), inbox: inbox)
    type = network == :instagram ? { 'type' => 'instagram_direct_message' } : {}
    chat = create(:conversation, account: inbox.account, inbox: inbox, contact: contact_inbox.contact, contact_inbox: contact_inbox,
                                 additional_attributes: type)
    shopper_writes(chat, wrote_at) if wrote_at
    chat
  end

  def shopper_writes(chat, time = Time.current)
    create(:message, account: chat.account, inbox: chat.inbox, conversation: chat, sender: chat.contact, message_type: :incoming, created_at: time)
  end

  # A message of the chat, stored as if it had been let through.
  def create_reply(chat, typed: false, **attributes)
    create(:message, { account: chat.account, inbox: chat.inbox, conversation: chat, message_type: :outgoing, content: 'Your parcel is found',
                       additional_attributes: typed ? { Inclamo::Meta::LateReplies::MARK => true } : {} }.merge(attributes))
  end

  # What was sent, in the order it was sent, for both networks.
  def watch_meta
    @sent = []
    bot = class_double(Facebook::Messenger::Bot).as_stubbed_const
    allow(bot).to receive(:deliver) { |payload, _page| (@sent << payload) && { message_id: "mid.#{@sent.size}" }.to_json }
    allow(Facebook::Messenger::Configuration::AppSecretProofCalculator).to receive(:call).and_return('proof')
    allow(HTTParty).to receive(:post) do |_url, options|
      @sent << options[:body]
      instance_double(HTTParty::Response, success?: true, parsed_response: { 'message_id' => "mid.#{@sent.size}" })
    end
  end

  attr_reader :sent
end

RSpec.configure { |config| config.include LateReplyHelpers }
