# frozen_string_literal: true

require 'rails_helper'

# The pages of messages a conversation is shown by, where some were read from
# the platform after others had been written here.
RSpec.describe MessageFinder do
  let(:shop) { create(:inclamo_marketplace_connection, :with_inbox) }
  let(:inbox) { shop.inbox }
  let(:conversation) { create(:conversation, account: inbox.account, inbox: inbox) }

  before { freeze_time }

  def write(content, ago, **more)
    create(:message, account: inbox.account, inbox: inbox, conversation: conversation, content: content, created_at: ago.seconds.ago, **more)
  end

  def page(**params)
    described_class.new(conversation, params).perform.map(&:content)
  end

  it 'has what was written before a note of the team and read after it' do
    first = write('Is the lamp in stock?', 60)
    note = write('I look in the storeroom.', 20, message_type: :outgoing, private: true)
    write('I need two of them.', 30)

    expect(page(before: note.id)).to eq(['Is the lamp in stock?', 'I need two of them.'])
    expect(page(after: first.id, before: note.id)).to eq(['Is the lamp in stock?', 'I need two of them.'])
    expect(page(before: first.id)).to eq([])
  end

  it 'shows each message once, page after page' do
    # Each was read after the one that was written after it, two of one moment among them.
    ago = (1..45).to_a.map { |number| number == 25 ? 24 : number }
    ago.each { |seconds| write("#{seconds} seconds ago", seconds) }
    seen = [conversation.messages.reorder(created_at: :desc, id: :desc).first]
    loop do
      earlier = described_class.new(conversation, { before: seen.first.id }).perform
      break if earlier.empty?

      seen = earlier.to_a + seen
    end

    expect(seen).to eq(conversation.messages.reorder(:created_at, :id).to_a)
    expect(seen.size).to eq(45)
  end

  it "goes on by the number where the message is not the conversation's, and in every other inbox" do
    note = write('I look in the storeroom.', 20)
    write('I need two of them.', 30)
    expect(page(before: note.id + 1000)).to eq(['I need two of them.', 'I look in the storeroom.'])

    shop.destroy!
    expect(page(before: note.id)).to eq([])
  end
end
