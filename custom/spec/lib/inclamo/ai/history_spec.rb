# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

# What the AI agent is told of a reply that did not arrive: the shopper does not
# have it, whatever the channel. Every word is made up.
RSpec.describe Inclamo::Ai::History do
  include AiServiceStubs

  include_context 'with the test marketplace'

  let(:account) { create(:account) }
  let(:website) { create(:channel_widget, account: account).inbox }
  let(:whatsapp) do
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false).inbox
  end
  let(:marketplace) { create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, account: account).inbox }
  let(:record) { connect_ai_agent(account, [website]) }

  # Each message as its text and what it says of its arrival.
  def read(inbox)
    conversation = create(:conversation, account: account, inbox: inbox)
    write = lambda do |content, **fields|
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, content: content, **fields)
    end
    write.call('Is it in stock?', message_type: :incoming, sender: conversation.contact)
    write.call('Two are left.', status: :delivered)
    write.call('Write to us elsewhere.', status: :failed, external_error: 'It was blocked.')
    write.call('It leaves today.', status: :sent)
    described_class.new(conversation, record).as_json[:messages].map { |message| message.slice(:text, :undelivered) }
  end

  it 'marks the reply that did not arrive, and no other, in every channel' do
    expect([website, whatsapp, marketplace].map { |inbox| read(inbox) }).to all(
      eq([{ text: 'Is it in stock?' }, { text: 'Two are left.' }, { text: 'Write to us elsewhere.', undelivered: true }, { text: 'It leaves today.' }])
    )
  end
end
