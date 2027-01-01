# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::MarketplaceThread do
  let(:connection) { create(:inclamo_marketplace_connection, :with_inbox) }
  let(:thread) { create(:inclamo_marketplace_thread, connection: connection) }
  let(:conversation) { create(:conversation, account: connection.account, inbox: connection.inbox) }

  it 'starts with nothing of it filed' do
    fresh = described_class.create!(connection: connection, kind: 'chat', external_id: '11_500_buyer')

    expect(fresh.reload).to have_attributes(site: '', conversation: nil, seen_marker: nil, read_marker: nil, closed: false, failures: 0,
                                            read_after: nil)
    expect(fresh).not_to be_waiting
  end

  describe 'one row for a dialog' do
    let(:same) { { connection: thread.connection, site: thread.site, kind: thread.kind, external_id: thread.external_id } }

    it 'holds in the table too' do
      second = build(:inclamo_marketplace_thread, **same)

      expect(second).not_to be_valid
      expect { second.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'lets another shop, another site and another kind have the same name' do
      expect(create(:inclamo_marketplace_thread, **same, connection: create(:inclamo_marketplace_connection))).to be_persisted
      expect(create(:inclamo_marketplace_thread, **same, site: 'bigl')).to be_persisted
      expect(create(:inclamo_marketplace_thread, **same, kind: 'review')).to be_persisted
    end
  end

  it 'is the only dialog of its conversation' do
    thread.update!(conversation: conversation)

    expect { create(:inclamo_marketplace_thread, connection: connection, conversation: conversation) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'stays, with the keys of its messages, when its conversation is deleted' do
    thread.update!(conversation: conversation)
    key = create(:inclamo_marketplace_message_key, thread: thread)

    Conversation.where(id: conversation.id).delete_all

    expect(thread.reload.conversation_id).to be_nil
    expect(key.reload.thread).to eq(thread)
  end

  it 'goes with its connection, and its keys go with it' do
    create(:inclamo_marketplace_message_key, thread: thread)
    other = create(:inclamo_marketplace_message_key)

    connection.destroy!
    Account.where(id: other.thread.connection.account_id).delete_all

    expect([described_class.count, Inclamo::MarketplaceMessageKey.count]).to eq([0, 0])
  end

  it 'knows the kinds and the subjects the adapters name, and no others' do
    expect(build(:inclamo_marketplace_thread, kind: 'letter')).not_to be_valid
    expect(build(:inclamo_marketplace_thread, subject_type: 'parcel')).not_to be_valid
    expect(build(:inclamo_marketplace_thread, kind: 'review', subject_type: 'product')).to be_valid
  end

  it 'keeps of a subject what there is room for, and no half of an address' do
    subject = Inclamo::Marketplaces::Values::Subject.new(type: 'product', id: '5', title: 'Lamp ' * 100, url: "https://market.example/#{'x' * 300}")

    thread.subject = subject
    thread.save!

    expect(thread.reload.subject).to eq(subject.with(title: subject.title.first(255), url: nil))
    expect(described_class.new.subject).to be_nil

    thread.subject = subject.with(id: '9' * 256)
    thread.save!
    expect(thread.reload.subject).to be_nil
  end

  it 'is begun once something of it is filed or erased, not while a message is only tried' do
    expect(thread).not_to be_begun
    key = create(:inclamo_marketplace_message_key, thread: thread, attempts: 1)
    expect(thread).not_to be_begun
    key.update!(chatwoot_message_id: 5)
    expect(thread).to be_begun

    other = create(:inclamo_marketplace_thread, connection: connection)
    described_class.forget!(described_class.where(id: other.id))
    expect(other).to be_begun
  end

  describe 'waiting' do
    it 'is a dialog whose last state is not filed, whatever is missing' do
      never_read = create(:inclamo_marketplace_thread, seen_marker: '5', read_marker: nil)
      went_on = create(:inclamo_marketplace_thread, seen_marker: '6', read_marker: '5')
      create(:inclamo_marketplace_thread, :read)
      create(:inclamo_marketplace_thread, seen_marker: nil, read_marker: nil)

      expect(described_class.waiting).to contain_exactly(never_read, went_on)
      expect(described_class.all.select(&:waiting?)).to contain_exactly(never_read, went_on)
    end

    it 'ends with the state that was filed, not with a later one' do
      thread.update!(seen_marker: '7', failures: 2, read_after: 1.minute.from_now)

      thread.read!('6', closed: true)
      expect(thread.reload).to be_waiting.and(have_attributes(read_marker: '6', closed: true, failures: 0, read_after: nil))

      thread.read!('7')
      expect(thread.reload).not_to be_waiting
      expect(thread).to be_closed
    end
  end

  describe 'what the platform has got since the last reading' do
    let(:message) { Struct.new(:external_id, :written_at) }
    let(:shown) { %w[1 2 3].map { |id| message.new(id, Time.current) } }

    before do
      create(:inclamo_marketplace_message_key, thread: thread, external_id: '1')
      thread.read!(thread.seen_marker, messages: shown.first(1))
    end

    it 'is every message without a key, and every one the last reading had not' do
      expect(thread.news(shown)).to eq(shown.drop(1))

      # Filed by somebody else while that reading was still at it, or after it.
      create(:inclamo_marketplace_message_key, thread: thread, external_id: '2')
      expect(thread.news_among(shown)).to eq(2)

      thread.read!(thread.seen_marker, messages: shown.first(2))
      expect(thread.news_among(shown)).to eq(1)
    end

    it 'has a reply of ours that is known by its id only after the reading' do
      key = create(:inclamo_marketplace_message_key, thread: thread, kind: 'pending', external_id: nil, part: 1, attempts: 1, chatwoot_message_id: 5)
      thread.read!(thread.seen_marker, messages: shown.first(2))
      key.update!(kind: 'sent', external_id: '2')

      expect(thread.news_among(shown.first(2))).to eq(1)
    end

    it 'does not change with a reading that names no messages, nor with that of another dialog' do
      create(:inclamo_marketplace_message_key, external_id: '1').thread.read!('9', messages: shown)
      create(:inclamo_marketplace_message_key, thread: thread, external_id: '2')
      thread.read!(thread.seen_marker)

      expect(thread.news_among(shown)).to eq(2)
    end

    it 'is all that is shown while the dialog was never read, but for what is older than the connection' do
      never_read = create(:inclamo_marketplace_thread)

      expect(never_read.news_among(shown)).to eq(3)
      expect(never_read.news_among([*shown, message.new('0', never_read.connection.started_at - 1)])).to eq(3)
    end
  end

  it 'waits a minute, five and then fifteen after each failure' do
    freeze_time
    waits = Array.new(5) do
      thread.put_off!
      (thread.reload.read_after - Time.current).to_i
    end

    expect(waits).to eq([60, 300, 900, 900, 900])
    expect(thread.failures).to eq(5)
    expect(described_class.waiting.due).to be_empty
    expect(described_class.failing).to contain_exactly(thread)
    travel_to(thread.read_after) { expect(described_class.waiting.due).to contain_exactly(thread) }
  end

  it "knows until when its messages are filed by the platform's time" do
    expect(thread.filed_until).to be_nil
    [3.days.ago, 2.days.ago].each do |time|
      message = create(:message, conversation: conversation, account: conversation.account, inbox: conversation.inbox, created_at: time)
      create(:inclamo_marketplace_message_key, thread: thread, chatwoot_message_id: message.id)
    end
    reply = create(:message, conversation: conversation, account: conversation.account, inbox: conversation.inbox)
    create(:inclamo_marketplace_message_key, thread: thread, kind: 'sent', part: 0, chatwoot_message_id: reply.id)

    expect(thread.filed_until).to be_within(1.second).of(2.days.ago)
  end

  describe '.forget!' do
    before do
      thread.update!(conversation: conversation, buyer_id: '11', subject_type: 'order', subject_id: '900', subject_title: 'Lamp for Pat',
                     subject_url: 'https://market.example/900', failures: 2, read_after: 1.hour.from_now)
    end

    it 'leaves nothing that names the buyer, and nothing to be read' do
      freeze_time
      key = create(:inclamo_marketplace_message_key, thread: thread)

      described_class.forget!(described_class.where(id: thread.id))

      expect(thread.reload).to have_attributes(conversation_id: nil, buyer_id: nil, subject_type: nil, subject_id: nil, subject_title: nil,
                                               subject_url: nil, failures: 0, read_after: nil, erased_at: Time.current)
      expect(thread).not_to be_waiting
      expect(key.reload).to be_received
    end

    it 'leaves the other dialogs alone' do
      other = create(:inclamo_marketplace_thread, connection: connection, buyer_id: '12')

      described_class.forget!(described_class.where(id: thread.id))

      expect(other.reload).to be_waiting.and(have_attributes(buyer_id: '12', erased_at: nil))
    end
  end
end
