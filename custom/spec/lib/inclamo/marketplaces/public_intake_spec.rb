# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/rozetka_public')

# What is kept of the questions and reviews a platform shows. That it is all of
# one page or nothing, and that nothing of a conversation follows.
RSpec.describe Inclamo::Marketplaces::PublicIntake do
  include_context 'with public texts on Rozetka'

  let(:values) { Inclamo::Marketplaces::Values }
  let(:questions) { shop.feeds.find_by!(key: 'questions') }

  # A text as an adapter gives it.
  def said(id, text, at = now, **fields)
    name = 'Pat Example' unless fields[:author] == 'shop'
    given = { external_id: id, author: 'buyer', author_name: name, text: text, details: {}, state: :published, reason: nil, written_at: at }
    values::PublicText.new(**given, **fields)
  end

  def question(id, *texts, kind: 'question')
    lamp = values::Subject.new(type: 'product', id: '501', title: 'Example Lamp', url: 'https://rozetka.com.ua/ua/501/p501/')
    values::PublicEntry.new(external_id: "item-comment:#{id}", kind: kind, subject: lamp, texts: texts)
  end

  def write(*entries, cursor: nil)
    described_class.new(shop.reload).page!(questions.reload, values::PublicPage.new(entries: entries, last: true), cursor)
  end

  def rows(id = 1)
    public_entry("item-comment:#{id}").public_texts.in_order
  end

  def entries
    Inclamo::Marketplaces::PublicEntries.new(account.id, account.inboxes)
  end

  # An answer that left from here, as PublicAnswers writes it down.
  def our_answer(text, **)
    create(:inclamo_marketplace_public_text, :unnamed, thread: public_entry('item-comment:1'), text: text, written_at: now, **)
  end

  it 'writes an entry with its texts, and where the list goes on' do
    questions.update!(problem: 'right_missing', failures: 3)

    expect(write(question(1, said('1', 'Is it warm?', now - 1.hour), said('2', 'Yes', author: 'shop')), cursor: 2)).to be(true)

    expect(public_entry('item-comment:1')).to have_attributes(kind: 'question', site: '', conversation_id: nil, buyer_id: nil, subject_id: '501',
                                                              subject_title: 'Example Lamp', closed: false, last_message_at: now - 1.hour)
    expect(public_entry('item-comment:1')).not_to be_waiting
    expect(rows.map { |row| [row.author, row.author_name, row.text, row.state] })
      .to eq([['buyer', 'Pat Example', 'Is it warm?', 'published'], ['shop', nil, 'Yes', 'published']])
    expect(questions.reload).to have_attributes(cursor: '2', problem: nil, failures: 0)
  end

  it 'makes no conversation, contact or message, tells nobody of anything, and starts no job' do
    shop.inbox.update!(greeting_enabled: true, greeting_message: 'Hello')
    allow(Rails.configuration.dispatcher).to receive(:dispatch)

    expect { write(question(1, said('1', 'Is it warm?'))) }.not_to have_enqueued_job

    expect(account.conversations.count + account.contacts.count + account.messages.count + account.notifications.count).to eq(0)
    expect(Rails.configuration.dispatcher).not_to have_received(:dispatch)
    expect(Inclamo::MarketplaceMessageKey.where(thread: shop.threads)).to be_empty
  end

  it 'changes nothing when the same page comes again' do
    page = question(1, said('1', 'Is it warm?', now - 1.hour), said('2', 'Yes', author: 'shop'))
    write(page)
    before = [public_entry('item-comment:1').attributes, rows.map(&:attributes)]
    travel(15.minutes)

    write(page)

    expect([public_entry('item-comment:1').attributes, rows.map(&:attributes)]).to eq(before)
  end

  it 'adds what was written under it since, and follows a text to another state' do
    write(question(1, said('1', 'Is it warm?', now - 1.hour, state: :in_review)))
    expect(public_entry('item-comment:1').closed).to be(true)

    write(question(1, said('1', 'Is it warm?', now - 1.hour), said('2', 'Tell me', now)))

    expect(public_entry('item-comment:1')).to have_attributes(closed: false, last_message_at: now)
    expect(rows.map { |row| [row.external_id, row.state] }).to eq([%w[1 published], %w[2 published]])
  end

  it 'costs a page nothing but the entry that cannot be written, and logs no word of it' do
    allow(Rails.logger).to receive(:warn)

    write(question(1, said('1', 'Is it warm?')), question(2, said('2', 'Broken', author: 'nobody')), question(3, said('3', 'Fine')))

    expect(shop.threads.public_entries.pluck(:external_id)).to contain_exactly('item-comment:1', 'item-comment:3')
    expect(Rails.logger).to have_received(:warn).with(satisfy { |line| line.include?('RecordInvalid') && line !~ /Broken|item-comment/ }).once
  end

  it 'writes nothing for a shop that was stopped, or given another key, while it was read' do
    intake = described_class.new(shop)
    page = values::PublicPage.new(entries: [question(1, said('1', 'Is it warm?'))], last: true)
    Inclamo::MarketplaceConnection.find(shop.id).update!(credential_digest: 'of another key')
    expect(intake.page!(questions, page, nil)).to be(false)

    Inclamo::MarketplaceConnection.find(shop.id).disconnect!
    expect(described_class.new(shop.reload).page!(questions, page, nil)).to be(false)
    expect(shop.threads.public_entries).to be_empty
  end

  describe 'an answer that left from here' do
    before { write(question(1, said('1', 'Is it warm?', now - 1.hour))) }

    it 'is known again by its words, whatever became of its signs, and keeps who gave it' do
      teammate = create(:user, account: account)
      ours = our_answer("Yes, it's warm!\n", user: teammate)

      write(question(1, said('1', 'Is it warm?', now - 1.hour), said('9', "Yes, it's  warm", nil, author: 'shop', state: :in_review)))

      expect(rows.last).to have_attributes(id: ours.id, external_id: '9', state: 'in_review', user_id: teammate.id, written_at: now, reason: nil)
      expect(rows.count).to eq(2)
    end

    it 'is not taken for one with other words, and one that has its name is never compared' do
      ours = our_answer('Yes')
      earlier = our_answer('Always', external_id: '8', state: 'published')

      write(question(1, said('1', 'Is it warm?', now - 1.hour), said('8', 'Always', author: 'shop'), said('9', 'Always', author: 'shop')))

      expect(ours.reload).to have_attributes(external_id: nil, state: 'unknown')
      expect(earlier.reload.external_id).to eq('8')
      expect(rows.count).to eq(4)
    end

    it 'is looked for no longer once it is published or blocked' do
      our_answer('Yes', external_id: '9', state: 'in_review')

      write(question(1, said('1', 'Is it warm?', now - 1.hour), said('9', 'Yes', author: 'shop', state: :blocked, reason: 'A link')))

      expect(rows.last).to have_attributes(state: 'blocked', reason: 'A link', check_at: nil)
    end

    it 'is blocked when it vanishes from the list for good' do
      our_answer('Yes', external_id: '9', state: 'in_review', reason: nil)
      page = question(1, said('1', 'Is it warm?', now - 1.hour))

      write(page)
      expect(rows.last.state).to eq('in_review')
      write(page)
      expect(rows.last).to have_attributes(state: 'blocked', reason: 'gone')
    end
  end

  describe 'after an author was erased' do
    before do
      write(question(1, said('1', 'Is it warm?', now - 2.hours), said('2', 'Hello', now - 1.hour)))
      rows.first.update!(erased_at: now, text: nil, author_name: nil)
    end

    it 'does not bring back what was erased, nor a text from before it, and takes what is new' do
      travel(1.hour)
      write(question(1, said('1', 'Is it warm?', now - 2.hours), said('2', 'Hello', now - 1.hour), said('3', 'Earlier', now - 30.minutes),
                     said('4', 'Later', now + 30.minutes)))

      expect(rows.map { |row| [row.external_id, row.text, row.author_name] })
        .to eq([['1', nil, nil], ['2', 'Hello', 'Pat Example'], ['4', 'Later', 'Pat Example']])
    end

    it 'takes what the shop had answered in the cabinet by then, where somebody else had written too' do
      page = question(1, said('1', 'Is it warm?', now - 2.hours), said('2', 'Hello', now - 1.hour),
                      said('3', 'It is', now - 30.minutes, author: 'shop'))
      expect(entries.page(waiting: true).rows).to eq([public_entry('item-comment:1')])

      write(page)

      expect(rows.last).to have_attributes(external_id: '3', author: 'shop', text: 'It is')
      expect(entries.page(waiting: true).rows).to be_empty
    end

    it 'does not take it where nobody else has: it is about whoever was erased' do
      rows.last.update!(erased_at: now, text: nil, author_name: nil)
      travel(1.hour)

      write(question(1, said('1', 'Is it warm?', now - 2.hours), said('3', 'It is, Pat', now - 30.minutes, author: 'shop'),
                     said('4', 'Later', now + 30.minutes)))

      expect(rows.map { |row| [row.external_id, row.text] }).to eq([['1', nil], ['2', nil], %w[4 Later]])
    end
  end
end
