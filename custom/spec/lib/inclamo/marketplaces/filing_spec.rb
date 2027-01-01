# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/marketplace_conversations')

# What becomes of the messages of a dialog here: whose they are, where they go
# and what follows from them. The dialog's past has its own file.
RSpec.describe Inclamo::Marketplaces::Filing do
  include ActiveJob::TestHelper
  include AiServiceStubs

  include_context 'with dialogs filed'

  describe 'a buyer who writes' do
    it 'has a conversation with his name, his text and the time he wrote' do
      market.write('101:7', "Good day!\n\nIs it in stock?\n- the red one", at: 40.seconds.ago)

      poll

      expect(conversation).to have_attributes(inbox: inbox, status: 'open', created_at: 40.seconds.ago, waiting_since: 40.seconds.ago,
                                              custom_attributes: { 'inclamo_channel' => 'test' })
      expect(conversation.contact).to have_attributes(name: 'Pat Example', phone_number: nil, email: nil)
      expect(conversation.contact_inbox.source_id).to eq('buyer-101:7')
      expect(lines.sole).to have_attributes(message_type: 'incoming', content: "Good day!\n\nIs it in stock?\n- the red one",
                                            sender: conversation.contact, created_at: 40.seconds.ago, source_id: 'm1', private: false)
      expect(dialog('101:7')).to have_attributes(waiting?: false, failures: 0)
    end

    it 'has all his messages in it, each once, however often the platform shows them' do
      market.write('101:7', 'One')
      market.write('101:8', 'Of another')
      poll
      market.write('101:7', 'Two', at: 30.seconds.from_now)
      market.write('101:7', 'Three', at: 40.seconds.from_now)
      poll_again
      orders.update!(cursor: '0')
      shop.threads.update_all(read_marker: 'before')

      expect { poll_again }.not_to change(Message, :count)
      expect(shown).to eq([%w[incoming One], %w[incoming Two], %w[incoming Three]])
      expect(shown('101:8')).to eq([['incoming', 'Of another']])
      expect(Conversation.where(inbox: inbox).count).to eq(2)
    end

    it 'has a message that was written before a reply of ours and read after it' do
      market.write('101:7', 'One')
      poll
      reply = create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :outgoing, content: 'Our reply',
                               created_at: 50.seconds.from_now)
      market.write('101:7', 'Two', at: 40.seconds.from_now)

      poll_again

      expect(shown.map(&:last)).to eq(['One', 'Two', 'Our reply'])
      expect(conversation.last_activity_at).to eq(Time.current)

      market.write('101:7', 'Three', author: :shop, at: reply.created_at - 2.seconds)
      conversation.update_columns(last_activity_at: reply.created_at)
      poll_again
      expect(shown.map(&:last)).to eq(['One', 'Two', 'Three', 'Our reply'])
      expect(conversation.last_activity_at).to eq(reply.created_at)
    end

    it 'is not taken for one nobody has answered for days when his message is read after an outage' do
      account.update!(auto_resolve_after: 60, auto_resolve_ignore_waiting: false)
      market.write('101:7', 'Before')
      poll
      conversation.resolved!
      market.write('101:7', 'During the outage', at: 1.minute.from_now)
      travel(3.hours)

      poll
      Conversations::ResolutionJob.perform_now(account: account)
      expect(conversation).to be_open

      travel(61.minutes)
      Conversations::ResolutionJob.perform_now(account: account)
      expect(conversation).to be_resolved
    end

    it 'keeps a long text, and one that Chatwoot would take for a template' do
      long = 'word ' * 20_000
      market.write('101:7', "#{long}{{ contact.name }}")
      market.write('101:7', 'Dear {{ contact.name }}', author: :shop)

      poll

      expect(lines.map(&:content)).to eq(["#{long}{{ contact.name }}", 'Dear {{ contact.name }}'])
    end

    it 'costs himself nothing with a text the database does not take, or one that is too long' do
      market.write('101:7', "a\u0000b\xC3")
      market.write('101:7', 'x' * 150_001)

      poll

      expect(lines.map { |line| line.content.size }).to eq([3, 149_999])
      expect(shop.reload.problem).to be_nil
    end

    it 'is one contact in all his dialogs, and is named once the platform names him' do
      buyer = Inclamo::Marketplaces::Values::Buyer
      nameless = buyer.new(key: '900', name: ' ', phone: nil, attributes: {})
      named = buyer.new(key: '900', name: 'Sam Sample', phone: nil, attributes: {})
      %w[101:7 101:8].each { |id| market.write(id) }
      market.set_buyer('101:7', nameless)
      market.set_buyer('101:8', nameless)
      poll
      expect(conversation.contact).to eq(conversation('101:8').contact)
      expect(conversation.contact.name).to eq('Buyer on Test Market')

      account.update!(locale: 'uk')
      market.write('101:8', at: 30.seconds.from_now)
      market.set_buyer('101:8', named)
      poll_again
      expect(conversation.contact.reload.name).to eq('Sam Sample')

      conversation.contact.update!(name: 'Sam, the regular')
      market.write('101:8', at: 90.seconds.from_now)
      poll_again
      expect(conversation.contact.reload.name).to eq('Sam, the regular')
    end

    it "is named in the account's language while the platform names nobody" do
      account.update!(locale: 'uk')
      market.write('101:7')
      market.set_buyer('101:7', nil)

      poll

      expect(conversation.contact.name).to eq('Покупець на Test Market')
      expect(conversation.contact_inbox.source_id).to eq('101:7')
    end
  end

  describe "a buyer's phone" do
    def phone_is(phone)
      buyer = Inclamo::Marketplaces::Values::Buyer.new(key: '900', name: 'Pat Example', phone: phone, attributes: {})
      market.set_buyer('101:7', buyer)
    end

    it 'is shown with his contact and leaves the contact alone that has it' do
      other = create(:contact, account: account, phone_number: '+15005550101', name: 'Robin')
      market.write('101:7')

      expect { poll }.not_to(change { other.reload.attributes })

      expect(conversation.contact).not_to eq(other)
      expect(conversation.contact).to have_attributes(name: 'Pat Example', phone_number: nil,
                                                      custom_attributes: { 'marketplace_phone' => '+15005550101' })
      expect(other.conversations).to be_empty
      expect(account.custom_attribute_definitions.contact_attribute.sole)
        .to have_attributes(attribute_key: 'marketplace_phone', attribute_display_name: 'Phone on the marketplace')
    end

    it 'keeps no message out when it is none, and is the one the platform gives now' do
      market.write('101:7')
      phone_is('call me, ext. 5')
      poll
      expect(conversation.contact.custom_attributes).to eq('marketplace_phone' => 'call me, ext. 5')

      market.write('101:7', at: 30.seconds.from_now)
      phone_is('+15005550102')
      poll_again
      expect(conversation.contact.reload.custom_attributes).to eq('marketplace_phone' => '+15005550102')
      expect(lines.size).to eq(2)
      expect(account.custom_attribute_definitions.count).to eq(1)
    end
  end

  describe 'the author of a message' do
    before do
      connect_ai_agent(account, [inbox])
      market.write('101:7', 'Is it in stock?', at: 30.seconds.ago)
    end

    it "is the shop, whose answer is shown as the shop's own and gives the conversation to the team" do
      poll
      expect(conversation).to have_attributes(status: 'pending', ai_assignee: be_present)
      expect(turns.call.size).to eq(1)
      market.write('101:7', 'Yes, it is.', author: :shop, at: 20.seconds.from_now)

      told = events_of { poll_again }

      expect(lines.last).to have_attributes(message_type: 'outgoing', content: 'Yes, it is.', sender: nil, status: 'delivered',
                                            created_at: 40.seconds.ago, source_id: 'm2',
                                            content_attributes: { 'external_echo' => true, 'inclamo_written_on' => 'Test Market' })
      expect(conversation).to have_attributes(status: 'open', ai_assignee: nil, waiting_since: nil, first_reply_created_at: 40.seconds.ago)
      expect(told.count('conversation.bot_handoff')).to eq(1)
      expect(turns.call.size).to eq(1)
    end

    it 'is the shop before we read: the AI agent never has the conversation' do
      market.write('101:7', 'Yes, it is.', author: :shop, at: 10.seconds.ago)
      market.write('101:7', 'And the red one?', at: 5.seconds.ago)

      told = events_of { poll }

      expect(shown).to eq([['incoming', 'Is it in stock?'], ['outgoing', 'Yes, it is.'], ['incoming', 'And the red one?']])
      expect(conversation).to have_attributes(status: 'open', ai_assignee: nil, waiting_since: 5.seconds.ago)
      expect(told).not_to include('conversation.bot_handoff')
      expect(turns.call).to be_empty
    end

    it "is the platform's machine by the shop's order: shown as the shop's, and the AI agent goes on" do
      market.write('101:7', 'We open at nine.', author: :automatic, at: 20.seconds.ago)

      poll

      expect(lines.last).to have_attributes(message_type: 'outgoing', sender: nil, status: 'delivered', content_attributes: {})
      expect(conversation).to have_attributes(status: 'pending', first_reply_created_at: nil, waiting_since: 30.seconds.ago)
      expect(turns.call.size).to eq(1)
    end

    it "is the platform: a line under its name between the messages in a buyer's dialog, and no turn of the AI agent" do
      market.write('101:7', 'Mind our rules.', author: :platform, at: 20.seconds.ago)
      market.write('101:7', 'The order was paid.', author: :system, at: 15.seconds.ago)
      market.write('101:7', nil, author: :system, label: 'inclamo.marketplaces.messages.unknown', at: 10.seconds.ago)

      poll

      expect(shown).to eq([['incoming', 'Is it in stock?'], ['activity', 'Test Market: Mind our rules.'], ['activity', 'The order was paid.'],
                           ['activity', '[A message the helpdesk cannot show. See it on Test Market.]']])
      expect(turns.call.size).to eq(1)
    end

    it 'is nobody known where a message has nothing at all to show' do
      market.write('101:7', ' ', at: 10.seconds.ago)
      account.update!(locale: 'uk')

      poll

      expect(shown.last).to eq(['activity', '[Повідомлення, яке хелпдеск не може показати. Його видно на Test Market.]'])
      expect(turns.call.size).to eq(1)
    end

    it 'does not send what the shop wrote back to the platform' do
      market.write('101:7', 'Yes, it is.', author: :shop, at: 10.seconds.ago)
      market.write('101:7', 'We open at nine.', author: :automatic, at: 5.seconds.ago)
      poll

      perform_enqueued_jobs(only: SendReplyJob)

      expect(lines.map(&:status)).to eq(%w[sent delivered delivered])
    end
  end

  describe "with the platform's own people on the other side" do
    before { test_market.other_side = :platform_operator }

    let(:line) { ['activity', 'An operator of Test Market writes here. The buyer does not see this conversation.'] }

    def operator_writes(id, text, **)
      market.write(id, text, author: :platform, **)
    end

    it 'says so above the first message, and has them as one contact whom the AI agent answers' do
      connect_ai_agent(account, [inbox])
      operator_writes('101:7', 'A buyer asks when it leaves.', at: 30.seconds.ago)

      poll

      expect(shown).to eq([line, ['incoming', 'A buyer asks when it leaves.']])
      expect(conversation.contact).to have_attributes(name: 'Operator of Test Market', phone_number: nil, custom_attributes: {})
      expect(lines.last.sender).to eq(conversation.contact)
      expect(lines.first).to have_attributes(sender: nil, source_id: nil, created_at: be < lines.last.created_at)
      expect(dialog('101:7').message_keys.count).to eq(1)
      expect(turns.call.size).to eq(1)
    end

    it 'has one contact for every dialog of the shop, whatever buyer the platform names, and leaves it the name a person gave' do
      operator_writes('101:7', 'About one order.')
      poll
      conversation.contact.update!(name: 'The call centre')
      operator_writes('101:8', 'About another.', at: 30.seconds.from_now)
      market.write('101:7', 'And again.', author: :platform, at: 40.seconds.from_now)

      poll_again

      expect(conversation('101:8').contact).to eq(conversation.contact)
      expect(conversation.contact.reload.name).to eq('The call centre')
      expect(account.contacts.count).to eq(1)
      expect(shown.count(line)).to eq(1)
      expect(shown('101:8').first).to eq(line)
    end

    it 'names whoever wrote each message, of the past too, and says it in the language of the account' do
      account.update!(locale: 'uk')
      operator_writes('101:7', 'Long ago', author_id: 71, author_name: 'Alex Example', at: 3.days.ago)
      operator_writes('101:7', 'Is it in stock?', author_id: 72, author_name: " Kim\u0000 Example ")
      market.write('101:7', 'It is.', author: :shop, author_id: 73, author_name: 'Sam Example', at: 1.second.from_now)
      operator_writes('101:7', 'Good', at: 2.seconds.from_now)

      poll_again

      expect(shown.first).to eq(['activity', 'Тут пише оператор Test Market. Покупець не бачить цієї розмови.'])
      expect(conversation.contact.name).to eq('Оператор Test Market')
      expect(lines.drop(1).map { |one| one.content_attributes['inclamo_author'] })
        .to eq([{ 'id' => '71', 'name' => 'Alex Example' }, { 'id' => '72', 'name' => 'Kim Example' }, { 'id' => '73', 'name' => 'Sam Example' }, nil])
    end

    it 'has none of it with a buyer on the other side' do
      test_market.other_side = :buyer
      market.write('101:7', 'Is it in stock?', author_id: 5, author_name: 'Pat Example')

      poll

      expect(shown).to eq([['incoming', 'Is it in stock?']])
      expect(lines.sole.content_attributes).to eq({})
      expect(conversation.contact.name).to eq('Pat Example')
    end

    it "takes a platform's own words where it has them" do
      I18n.backend.store_translations(:en, inclamo: { marketplaces: { platforms: { test: { contact: 'Test operator', opening: 'About order %{subject}.' } } } })
      market.write('101:7', 'Is it in stock?', author: :platform, subject: Inclamo::Marketplaces::Values::Subject.new(type: 'order', id: '900', title: nil, url: nil))

      poll

      expect([shown.first.last, conversation.contact.name]).to eq(['About order 900.', 'Test operator'])
    ensure
      I18n.backend.reload!
    end
  end

  it 'opens no conversation by the lines of a machine alone, and shows them above the first message of somebody' do
    market.write('101:7', 'The order was paid.', author: :system)
    market.write('101:7', 'We open at nine.', author: :automatic)
    poll

    expect(Conversation.where(inbox: inbox)).to be_empty
    expect(dialog('101:7').message_keys).to be_empty
    expect(dialog('101:7')).not_to be_waiting

    market.write('101:7', 'Good day', at: 30.seconds.from_now)
    poll_again
    expect(shown).to eq([['activity', 'The order was paid.'], ['outgoing', 'We open at nine.'], ['incoming', 'Good day']])
  end

  describe 'a conversation that was resolved' do
    before do
      market.write('101:7', 'One')
      poll
      conversation.resolved!
      travel(1.minute)
      market.write('101:7', 'Two')
    end

    it 'is taken up again by a new message' do
      poll

      expect(conversation).to be_open
      expect(shown.map(&:last)).to include('One', 'Two')
      expect(Conversation.where(inbox: inbox).count).to eq(1)
    end

    it 'goes to the AI agent again where it answers the inbox' do
      connect_ai_agent(account, [inbox])

      poll

      expect(conversation).to be_pending
      expect(turns.call.size).to eq(1)
    end

    it 'goes to the team when the shop has answered the message already' do
      connect_ai_agent(account, [inbox])
      market.write('101:7', 'Yes', author: :shop, at: 1.second.from_now)
      travel(2.seconds)

      poll

      expect(conversation).to have_attributes(status: 'open', ai_assignee: nil, waiting_since: nil)
      expect(turns.call).to be_empty
    end

    it 'stays resolved when only the shop wrote' do
      poll
      conversation.resolved!
      market.write('101:7', 'Thank you for the order.', author: :shop, at: 30.seconds.from_now)

      poll_again

      expect(conversation).to be_resolved
      expect(lines.map(&:content)).to include('Thank you for the order.')
    end

    it 'stays resolved when the buyer is muted, and still holds what he wrote' do
      conversation.mute!

      poll

      expect(conversation).to be_resolved
      expect(shown.map(&:last)).to include('Two')
    end
  end

  it "keeps a muted buyer's new dialog resolved, also one the shop answered" do
    connect_ai_agent(account, [inbox])
    market.write('101:7')
    poll
    conversation.contact.update!(blocked: true)
    market.write('101:8', 'Me again', at: 10.seconds.from_now)
    market.set_buyer('101:8', market.buyer_of('101:7'))
    market.write('101:8', 'We know', author: :shop, at: 20.seconds.from_now)

    poll_again

    expect(conversation('101:8')).to have_attributes(status: 'resolved', contact: conversation.contact)
    expect(turns.call.size).to eq(1)
  end

  it 'counts as unread what somebody could not have seen, and nothing more' do
    market.write('101:7', 'One')
    poll
    travel(1.minute)
    conversation.update!(agent_last_seen_at: Time.current, assignee_last_seen_at: Time.current)
    market.write('101:7', 'Two', at: 30.seconds.ago)

    poll

    expect(conversation.unread_incoming_messages.map(&:content)).to eq(['Two'])
    expect(conversation.assignee_unread_messages.map(&:content)).to eq(['Two'])
  end

  describe 'a time that is no time' do
    it 'is now, and the order stays' do
      market.write('101:7', 'Of 1970', at: Time.zone.at(0))
      market.write('101:7', 'Good day', at: 10.seconds.ago)
      market.write('101:7', 'Of next year', at: 1.year.from_now)
      allow(market).to receive(:reading).and_wrap_original do |original, id, _since|
        original.call(id, Time.zone.at(0))
      end

      poll

      expect(lines.map(&:created_at)).to all(be_between(10.seconds.ago, 1.second.from_now))
      expect(lines.map(&:content)).to eq(['Good day', 'Of 1970', 'Of next year'])
      expect { poll_again }.not_to change(Message, :count)
    end

    it 'does not turn round messages of one second' do
      texts = %w[One Two Three Four]
      texts.first(3).each { |text| market.write('101:7', text, at: 10.seconds.ago) }
      poll
      market.write('101:7', texts.last, at: 10.seconds.ago)
      poll_again

      expect(lines.map(&:content)).to eq(texts)
      expect(lines.map(&:created_at).uniq.size).to eq(4)
      expect(lines.map { |line| line.created_at.to_i }.uniq.size).to eq(1)
    end
  end

  describe 'what somebody deleted' do
    before do
      market.write('101:7', 'One')
      poll
    end

    it 'does not come back with a conversation: the next message opens another' do
      conversation.destroy!
      travel(1.minute)
      market.write('101:7', 'Two')
      poll

      expect(shown).to eq([%w[incoming Two]])
      expect(Conversation.where(inbox: inbox).count).to eq(1)
    end

    it 'does not hold a message back that comes while its contact is being deleted' do
      old = conversation
      ContactInbox.find(old.contact_inbox_id)
      Contact.where(id: old.contact_id).delete_all
      travel(1.minute)
      market.write('101:7', 'Two')
      poll

      expect(conversation).not_to eq(old)
      expect(shown).to eq([%w[incoming Two]])
      expect(conversation.contact.name).to eq('Pat Example')
    end

    it 'does not come back with an erased buyer, though the platform was asked before that' do
      travel(1.minute)
      market.write('101:7', 'Two')
      market.in_lists = true
      thread = dialog('101:7')
      messages = market.reading('101:7', 1.day.ago).messages
      Inclamo::MarketplaceThread.forget!(shop.threads)
      Conversation.where(inbox: inbox).destroy_all
      travel(1.second)

      expect(described_class.call(thread, messages: messages, buyer: market.buyer_of('101:7'))).to be(true)

      expect(Conversation.where(inbox: inbox)).to be_empty
      expect(dialog('101:7').buyer_id).to be_nil
    end
  end

  describe 'a shop that goes while it is read' do
    before { market.write('101:7') }

    it 'gets nothing filed once it is disconnected' do
      market.meanwhile[[:list, 'reviews']] = -> { Inclamo::MarketplaceConnection.find(shop.id).disconnect! }
      market.in_lists = true

      poll

      expect(Conversation.where(inbox: inbox)).to be_empty
    end

    it 'stops the reading without an error when its inbox or its account is deleted' do
      market.in_lists = true
      ids = shop.slice(:inbox_id, :account_id)
      [-> { Inbox.find(ids['inbox_id']).destroy! }, -> { Account.where(id: ids['account_id']).delete_all }].each do |deleted|
        shop.feeds.update_all(cursor: nil)
        ActiveRecord::Base.transaction(requires_new: true) do
          market.meanwhile[[:list, 'reviews']] = deleted
          expect { poll(Inclamo::MarketplaceConnection.find(shop.id)) }.not_to raise_error
          expect(market.meanwhile).to be_empty
          expect(Message.where(inbox_id: ids['inbox_id'])).to be_empty
          raise ActiveRecord::Rollback
        end
      end
    end
  end
end
