# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')
require Rails.root.join('custom/spec/support/marketplace_reading')

# Two workers at one dialog, and somebody who deletes its conversation, each
# with a database connection of its own.
RSpec.describe Inclamo::Marketplaces::Filing do
  self.use_transactional_tests = false

  include_context 'with a connected test shop'

  let(:thread) { create(:inclamo_marketplace_thread, connection: shop, external_id: '101:7') }

  before { 3.times { |n| market.write('101:7', "Text #{n}", at: (10 - n).seconds.ago) } }

  after do
    account = shop.account
    Message.where(account_id: account.id).delete_all
    Conversation.where(account_id: account.id).delete_all
    ContactInbox.where(inbox_id: shop.inbox_id).delete_all
    Contact.where(account_id: account.id).delete_all
    CustomAttributeDefinition.where(account_id: account.id).delete_all
    Inclamo::MarketplaceConnection.where(account_id: account.id).delete_all
    remove_account(account)
  end

  def filing
    described_class.new(Inclamo::MarketplaceThread.find(thread.id), market.reading('101:7', 1.day.ago).messages, market.buyer_of('101:7'))
  end

  it 'file every message once, in one conversation' do
    first = filing
    second = filing

    waited, *answers = one_held(first, :still_to_file, -> { first.call }, -> { second.call })

    expect(waited).to be(true)
    expect(answers).to eq([true, true])
    expect(Conversation.where(inbox_id: shop.inbox_id).count).to eq(1)
    expect(Message.unscoped.where(inbox_id: shop.inbox_id).order(:created_at).pluck(:content)).to eq(['Text 0', 'Text 1', 'Text 2'])
  end

  it 'neither waits for the other for ever nor loses a message when the conversation is deleted meanwhile' do
    filing.call
    old = Conversation.find_by!(inbox_id: shop.inbox_id)
    # Seen after that was written, so that the filing changes the conversation too.
    old.update!(agent_last_seen_at: 1.minute.from_now)
    market.write('101:7', 'After that')
    late = filing

    waited, answer, = one_held(late, :still_to_file, -> { late.call }, -> { old.destroy! })
    expect(waited).to be(true)
    expect(answer).to be(true)
    expect(thread.reload.conversation_id).to be_nil

    market.write('101:7', 'And later')
    expect(filing.call).to be(true)
    expect(thread.reload.conversation.messages.pluck(:content)).to eq(['And later'])
  end

  it 'leave nothing of a buyer in the dialog when he is erased meanwhile' do
    late = filing

    waited, answer, = one_held(late, :still_to_file, -> { late.call }, -> { Inclamo::MarketplaceThread.forget!(shop.threads) })
    expect(waited).to be(true)
    expect(answer).to be(true)
    expect(thread.reload).to have_attributes(conversation_id: nil, buyer_id: nil)
    expect { filing.call }.not_to(change { Message.unscoped.where(inbox_id: shop.inbox_id).count })
  end
end
