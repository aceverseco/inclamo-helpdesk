# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/marketplace_conversations')

# One trouble does not stop the rest, and no message goes without a word.
RSpec.describe Inclamo::Marketplaces::Filing do
  include ActiveJob::TestHelper
  include AiServiceStubs

  include_context 'with dialogs filed'

  let(:errors) { Inclamo::Marketplaces::Error }
  let(:passed_over) { ['activity', '[One message could not be read. See it on Test Market.]'] }

  def trouble
    shop.reload
    [shop.problem, shop.problem_conversation&.display_id]
  end

  def key_of(message_id)
    Inclamo::MarketplaceMessageKey.find_by(external_id: message_id)
  end

  # Something Chatwoot refuses in one message, for as long as the block says.
  def refuse_message(text)
    allow_any_instance_of(Message).to receive(:prevent_message_flooding).and_wrap_original do |original| # rubocop:disable RSpec/AnyInstance
      message = original.receiver
      message.content == text && yield ? message.errors.add(:base, "refused: #{text}") : original.call
    end
  end

  describe 'a message that makes no sense' do
    before do
      market.write('101:7', 'Before', at: 40.seconds.ago)
      market.write('101:7', nil, author: :system, unreadable: true, at: 30.seconds.ago)
      market.write('101:7', 'After', at: 20.seconds.ago)
    end

    it 'is tried after one minute and five, then passed over with a line in its place, while the others are there at once', :aggregate_failures do
      poll
      expect(shown.map(&:last)).to eq(%w[Before After])
      expect(trouble).to eq(['dialog_unreadable', conversation.display_id])

      travel(61.seconds)
      poll
      expect(key_of('m2')).to have_attributes(kind: 'received', attempts: 2, chatwoot_message_id: nil)
      travel(4.minutes)
      poll
      expect(key_of('m2').attempts).to eq(2)
      expect(shown.size).to eq(2)

      travel(61.seconds)
      poll
      expect(shown).to eq([%w[incoming Before], passed_over, %w[incoming After]])
      expect(key_of('m2')).to have_attributes(kind: 'skipped', reason: 'passed_over', attempts: 3)
      expect(dialog('101:7')).to have_attributes(waiting?: false, failures: 0)
      # When the buyer's messages came in: a line about one is nobody's word.
      expect(conversation.last_activity_at).to eq(Time.utc(2026, 12, 28, 10, 0, 0))
      expect(trouble).to eq(['message_passed_over', conversation.display_id])
      expect { 3.times { poll_again } }.not_to change(Message, :count)
    end

    it 'does not hold up what the buyer writes next, which does not count as another try' do
      poll
      travel(61.seconds)
      poll
      4.times do |n|
        market.write('101:7', "Next #{n}")
        travel(10.seconds)
        poll
        expect(shown.last).to eq(['incoming', "Next #{n}"])
      end

      expect(key_of('m2').attempts).to eq(2)
      travel(5.minutes)
      market.write('101:7', 'Last')
      market.in_lists = true
      poll
      expect(shown).to include(passed_over)
    end

    it 'is still tried when it is older than what was filed since' do
      market.write('101:8', nil, author: :system, unreadable: true, at: 5.hours.ago)
      market.write('101:8', 'Hours later', at: 10.seconds.ago)
      poll
      travel(61.seconds)
      poll
      travel(301.seconds)
      poll

      expect(shown('101:8')).to eq([passed_over, ['incoming', 'Hours later']])
    end

    it 'is read when the platform shows it right again' do
      poll
      market.mend('m2', author: :buyer, text: 'Now readable')
      travel(61.seconds)
      poll

      expect(shown.map(&:last)).to eq(['Before', 'Now readable', 'After'])
      expect(trouble).to eq([nil, nil])
    end
  end

  it 'opens no conversation by what cannot be read, names it on the settings page, and says it once there is one' do
    market.write('101:7', nil, author: :system, unreadable: true)
    poll
    [61, 301].each do |seconds|
      travel(seconds.seconds)
      poll
    end
    expect(Conversation.where(inbox: inbox)).to be_empty
    expect(trouble).to eq(['message_passed_over', nil])

    market.write('101:7', 'Good day')
    poll_again
    expect(shown).to eq([passed_over, ['incoming', 'Good day']])
    expect(trouble).to eq(['message_passed_over', conversation.display_id])
  end

  describe 'a message Chatwoot refuses' do
    it 'costs itself, and is there once it is taken' do
      refused = true
      refuse_message('No') { refused }
      market.write('101:7', 'One', at: 30.seconds.ago)
      market.write('101:7', 'No', at: 20.seconds.ago)
      market.write('101:7', 'Three', at: 10.seconds.ago)
      logged = []
      allow(Rails.logger).to receive(:warn) { |line| logged << line }

      poll
      expect(shown.map(&:last)).to eq(%w[One Three])
      expect(logged.grep(/message m2/).sole).to include('ActiveRecord::RecordInvalid', 'try 1 of 3').and(satisfy { |line| line.exclude?('refused') })

      refused = false
      travel(61.seconds)
      poll
      expect(shown.map(&:last)).to eq(%w[One No Three])
      expect(trouble).to eq([nil, nil])
    end

    it 'leaves no empty conversation, contact or lost message behind when it is the only one' do
      refused = true
      refuse_message('No') { refused }
      market.write('101:7', 'Long ago', at: 3.days.ago)
      market.write('101:7', 'No')

      poll
      expect([Conversation, Contact, Message].map { |model| model.where(account: account).count }).to eq([0, 0, 0])
      expect(dialog('101:7')).to have_attributes(conversation_id: nil, waiting?: true, failures: 1)
      expect(key_of('m2')).to have_attributes(attempts: 1, chatwoot_message_id: nil)

      refused = false
      travel(61.seconds)
      poll
      expect(shown).to eq([['incoming', 'Long ago'], %w[incoming No]])
    end

    it 'is not to blame for a database that is busy: nothing of the reading is there, and no try is counted' do
      busy = true
      allow_any_instance_of(Message).to receive(:prevent_message_flooding) { raise ActiveRecord::Deadlocked, 'busy' if busy } # rubocop:disable RSpec/AnyInstance
      market.write('101:7', 'One')
      poll
      expect(Conversation.where(inbox: inbox)).to be_empty
      expect(Inclamo::MarketplaceMessageKey.count).to eq(0)

      busy = false
      travel(61.seconds)
      poll
      expect(shown).to eq([%w[incoming One]])
    end
  end

  # It had something new when it was listed, and is gone when it is to be read.
  describe 'a dialog the platform has no more' do
    # At once, after a minute and after five more.
    def three_tries
      [0, 61, 301].each do |seconds|
        travel(seconds.seconds)
        poll
      end
    end

    def write(text)
      travel(1.minute)
      market.write('101:7', text)
    end

    before { market.failures[[:read, '101:7']] = errors::NotFound.new('test answered 404') }

    it 'is given up after the tries a message has, and its conversation says so once', :aggregate_failures do
      market.failures.clear
      market.write('101:7', 'Before')
      poll
      market.failures[[:read, '101:7']] = errors::NotFound.new('test answered 404')
      write('Never seen')
      poll
      travel(61.seconds)
      poll
      expect([dialog('101:7').failures, trouble]).to eq([2, ['dialog_unreadable', conversation.display_id]])
      expect(shown).to eq([%w[incoming Before]])
      travel(301.seconds)
      poll

      expect(shown).to eq([%w[incoming Before], passed_over])
      expect(dialog('101:7')).to have_attributes(waiting?: false, failures: 0)
      expect(trouble).to eq(['message_passed_over', conversation.display_id])
      test_market.calls.clear
      3.times { poll_again }
      expect(calls(:read)).to be_empty

      # A list that goes on showing it brings no second line.
      write('Never seen either')
      poll
      expect(shown.size).to eq(2)
      expect(dialog('101:7')).not_to be_waiting
    end

    it 'is given up without a conversation too, and with it the trouble that named it' do
      market.write('101:7', 'Never seen')
      three_tries

      expect(dialog('101:7')).to have_attributes(waiting?: false, conversation_id: nil)
      expect(trouble).to eq(['message_passed_over', nil])
      travel(8.days)
      poll
      expect(trouble).to eq([nil, nil])
    end

    it 'comes in with all that was written once the platform has it again' do
      market.write('101:7', 'Seen later')
      three_tries

      market.failures.clear
      write('And this')
      poll

      expect(shown.map(&:last)).to eq(['Seen later', 'And this'])
      expect(dialog('101:7')).not_to be_waiting
    end
  end

  describe 'the word on the settings page of a message that was passed over' do
    before do
      market.write('101:7', 'One')
      market.write('101:7', nil, author: :system, unreadable: true)
      poll
      [61, 301].each do |seconds|
        travel(seconds.seconds)
        poll
      end
    end

    it 'is shown at first' do
      expect(trouble).to eq(['message_passed_over', conversation.display_id])
    end

    it 'goes away when its conversation is resolved' do
      conversation.resolved!
      poll_again
      expect(trouble).to eq([nil, nil])
    end

    it 'goes away when its conversation is deleted' do
      conversation.destroy!
      poll_again
      expect(trouble).to eq([nil, nil])
    end

    it 'goes away in a week' do
      travel(6.days)
      poll
      expect(trouble.first).to eq('message_passed_over')
      travel(1.day + 1.second)
      poll
      expect(trouble).to eq([nil, nil])
    end

    it 'gives way to what is worse' do
      market.failures[[:list, 'reviews']] = errors::Forbidden.new('test answered 403')
      travel(16.minutes)
      poll
      expect(trouble).to eq(['right_missing', nil])
    end
  end

  it 'passes over nothing in a dialog the platform does not give for an hour, while others go on' do
    market.write('101:7', 'Before')
    poll
    market.failures[[:read, '101:7']] = errors::Unavailable.new('test answered 500')
    market.write('101:7', 'While it failed', at: 30.seconds.from_now)
    travel(1.minute)
    asked = Array.new(60) do |minute|
      market.write('101:8', "Minute #{minute}", at: Time.current)
      poll
      expect(shown('101:8').size).to eq(minute + 1)
      expect(trouble).to eq(['dialog_unreadable', conversation.display_id])
      travel(1.minute)
      calls(:read).count { |call| call.second == '101:7' }
    end
    expect(asked.last).to be_between(6, 8)

    market.failures.clear
    travel(15.minutes)
    poll
    expect(shown.map(&:last)).to eq(['Before', 'While it failed'])
    expect(trouble).to eq([nil, nil])
  end

  describe 'a key the platform refuses' do
    before do
      connect_ai_agent(account, [inbox])
      market.write('101:7', 'One')
      poll
      market.failures[[:list, 'orders']] = errors::Unauthorized.new('test answered 401')
      market.write('101:7', 'Two', at: 30.seconds.from_now)
    end

    it 'gives the conversations of the AI agent to the team and stops asking' do
      told = events_of { poll_again }

      expect(shop.reload).to have_attributes(status: 'refused', problem: 'key_refused')
      expect(conversation).to have_attributes(status: 'open', ai_assignee: nil)
      expect(told.count('conversation.bot_handoff')).to eq(1)
      test_market.calls.clear
      poll_again
      expect(calls).to be_empty
    end

    it 'goes on where it stopped with another one' do
      poll_again
      market.failures.clear
      test_market.shops = { 'another-key' => nil }
      travel(3.hours)
      Inclamo::Marketplaces::ReplaceCredentials.call(connection: shop.reload, credentials: { 'token' => 'another-key' }, expires_on: '2027-03-31')

      poll

      expect(shown.map(&:last)).to include('One', 'Two')
      expect(lines.count { |line| line.content == 'Two' }).to eq(1)
      expect(shop.reload).to have_attributes(status: 'connected', problem: nil)
    end
  end

  describe 'a second key of a shop' do
    let(:other) do
      create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'test', external_account_id: '101', connected_at: 2.days.ago)
    end

    before do
      # As on a platform where two dialogs may be with somebody else.
      allow(test_market).to receive(:own_account) do |ids|
        numbers = ids.map { |id| id.split(':').first }.tally
        numbers.key(numbers.values.max) if numbers.values.max.to_i > 2
      end
    end

    # It reads what this one reads.
    def poll_the_other
      Inclamo::Marketplaces::Poll.call(other.id, other.feeds.ids, Time.current)
    end

    it 'is stopped once the names of three dialogs tell it, and nothing more is filed' do
      connect_ai_agent(account, [inbox])
      market.write('101:1')
      market.write('101:2')
      poll_the_other
      poll
      expect(shop.reload).to have_attributes(status: 'connected', external_account_id: nil)
      market.write('101:3', at: 30.seconds.from_now)
      travel(20.seconds)
      poll_the_other

      poll_again

      expect(shop.reload).to have_attributes(status: 'refused', problem: 'connected_elsewhere', external_account_id: nil)
      expect(Conversation.where(inbox: inbox).pluck(:status)).to eq(%w[open open])
      expect(other.reload).to have_attributes(status: 'connected', external_account_id: '101')
    end

    it 'is the one that got its key later, also when that one knew its number first' do
      other.update!(key_entered_at: 1.hour.ago)
      3.times { |n| market.write("101:#{n}") }
      poll_the_other

      poll

      expect(other.reload).to have_attributes(status: 'refused', problem: 'connected_elsewhere', external_account_id: nil)
      expect(shop.reload).to have_attributes(status: 'connected', external_account_id: '101')
      expect(Conversation.where(inbox: inbox).count).to eq(3)
    end

    it 'goes on once it has a key of another shop, whatever the names of its earlier dialogs say' do
      other.update!(external_account_id: nil)
      3.times { |n| market.write("101:#{n}") }
      poll
      poll(other)
      expect(shop.reload).to have_attributes(status: 'refused', problem: 'connected_elsewhere', external_account_id: nil)

      test_market.reset!
      test_market.shops = { 'key-of-another-shop' => nil }
      travel(1.minute)
      Inclamo::Marketplaces::ReplaceCredentials.call(connection: shop, credentials: { 'token' => 'key-of-another-shop' }, expires_on: '2027-03-31')
      test_market.dialogs.write('102:1', 'Is it in stock?')
      poll

      expect(shop.reload).to have_attributes(status: 'connected', problem: nil)
      expect(shown('102:1')).to eq([['incoming', 'Is it in stock?']])
      expect(other.reload).to have_attributes(status: 'connected', external_account_id: '101')
    end

    it 'is none where the other one was disconnected' do
      other.disconnect!
      3.times { |n| market.write("101:#{n}") }

      poll

      expect(shop.reload).to have_attributes(status: 'connected', external_account_id: '101')
    end
  end
end
