# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')
require Rails.root.join('custom/spec/support/marketplace_reading')

# Two workers at one reply, or at one dialog, each with a database connection of
# its own. Everybody gets the dialog's turn here, as if it had ended before its
# holder did: that a reply leaves once rests on its keys alone.
RSpec.describe Inclamo::Marketplaces::Sending do
  self.use_transactional_tests = false

  include_context 'with a connected test shop'

  let(:inbox) { shop.inbox }
  let(:thread) { shop.threads.find_by!(external_id: '101:7') }
  let(:person) { create(:user, account: shop.account) }
  let(:sending) { test_market.sending }
  let(:message) do
    Message.create!(account: shop.account, inbox: inbox, conversation: thread.conversation, message_type: :outgoing, content: 'Yes, it is',
                    sender: person)
  end

  before do
    market.write('101:7', 'Is it in stock?', at: 5.seconds.ago)
    poll
    message
    turn = instance_double(Inclamo::Marketplaces::Sending::Turn, go_on!: nil)
    allow(Inclamo::Marketplaces::Sending::Turn).to receive(:take) { |_thread_id, &block| block.call(turn) || true }
  end

  after do
    account = shop.account
    Message.where(account_id: account.id).delete_all
    Conversation.where(account_id: account.id).delete_all
    ContactInbox.where(inbox_id: shop.inbox_id).delete_all
    Contact.where(account_id: account.id).delete_all
    CustomAttributeDefinition.where(account_id: account.id).delete_all
    Inclamo::MarketplaceConnection.where(account_id: account.id).delete_all
    remove_account(account, person)
  end

  def leave
    SendReplyJob.perform_now(message.id)
    :done
  end

  def key
    Inclamo::MarketplaceMessageKey.parts_of(message.id).sole
  end

  def arrived
    sending.arrived.map(&:last)
  end

  it 'write the key where others see it before the request, and hold no transaction during it' do
    seen = nil
    sending.turns << lambda { |_id|
      seen = [apart { Inclamo::MarketplaceMessageKey.uncertain.where(chatwoot_message_id: message.id).count }.value,
              Inclamo::MarketplaceMessageKey.connection.transaction_open?]
    }

    leave

    expect(seen).to eq([1, false])
  end

  it 'send a reply once when its job runs twice at the same moment' do
    expect(together(-> { leave }, -> { leave })).to eq(%i[done done])

    expect(arrived).to eq(['Yes, it is'])
    expect(message.reload).to have_attributes(status: 'sent', external_error: nil)
  end

  describe 'one that has read that the reply has not left yet, and' do
    let(:read) { Queue.new }
    let(:go_on) { Queue.new }
    let(:late) { apart { (Thread.current[:to_be_held] = true) && leave } }

    # It is held right before it writes down that the reply leaves.
    before do
      queues = [read, go_on]
      allow(Inclamo::Marketplaces::Sending::Parts).to receive(:new).and_wrap_original do |original, *args|
        parts = original.call(*args)
        next parts unless Thread.current[:to_be_held]

        parts.define_singleton_method(:begin!) do |key|
          queues.first << true
          queues.last.pop(timeout: 10)
          super(key)
        end
        parts
      end
      late
      read.pop(timeout: 10)
    end

    it 'goes on after another has sent it, does not send it again' do
      leave
      go_on << true

      expect(late.value).to eq(:done)
      expect(arrived).to eq(['Yes, it is'])
      expect(message.reload).to have_attributes(status: 'sent', source_id: 'm2')
    end

    it 'goes on during the request of another, does not send it again' do
      sending.turns << ->(_id) { (go_on << true) && late.value }

      leave

      expect(arrived).to eq(['Yes, it is'])
      expect(message.reload).to have_attributes(status: 'sent', source_id: 'm2')
    end
  end

  it 'send a reply once when the second comes during the request' do
    sending.turns << ->(_id) { apart { leave }.value }

    leave

    expect(arrived).to eq(['Yes, it is'])
    expect(message.reload).to have_attributes(status: 'sent', source_id: 'm2')
  end

  it 'come to one id when the answer and a reading bring it at the same moment' do
    sending.names = :other
    waited = nil
    sending.turns << lambda { |_id|
      late = Inclamo::Marketplaces::Sending::OwnReplies.new(thread, test_market)
      messages = market.reading('101:7', 1.hour.ago).messages
      parts = Inclamo::Marketplaces::Sending::Parts.new(thread, message.id, test_market)
      delivery = Inclamo::Marketplaces::Values::Delivery.new(external_id: 'sent-m2', state: :accepted, reason: nil)
      waited, = one_held(Inclamo::Marketplaces, :adapter, -> { late.read_back!(messages) }, -> { parts.arrived!(key, delivery) })
    }

    leave

    expect(waited).to be(true)
    expect(key).to have_attributes(kind: 'sent', external_id: 'm2')
    expect(message.reload.source_id).to eq('m2')
  end

  it 'decide once about a reply that nobody answered for' do
    sending.turns << [:lost, Inclamo::Marketplaces::Error::Timeout.new]
    leave
    key.update!(check_at: 1.second.ago)

    settle = -> { Inclamo::Marketplaces::Settle.call(thread.id) }
    expect { together(settle, settle, -> { leave }) }.not_to raise_error

    expect(arrived).to eq(['Yes, it is'])
    expect(message.reload).to have_attributes(status: 'sent', source_id: 'm2')
  end

  it 'do not wait for ever for whoever deletes the conversation' do
    sending.turns << [:lost, Inclamo::Marketplaces::Error::Timeout.new]
    leave
    own = Inclamo::Marketplaces::Sending::OwnReplies.new(thread, test_market)
    messages = market.reading('101:7', 1.hour.ago).messages
    conversation = Conversation.find(thread.conversation_id)

    waited, = one_held(Inclamo::Marketplaces, :adapter, -> { own.read_back!(messages) }, -> { conversation.destroy! })

    expect(waited).to be(true)
    expect(key).to be_sent
    expect(thread.reload.conversation_id).to be_nil
  end
end
