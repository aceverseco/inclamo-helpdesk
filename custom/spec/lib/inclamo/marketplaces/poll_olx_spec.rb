# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/olx_account')

# An OLX account from its chats to the conversations (capability olx-chat): what
# OLX may do that the list, the reading and the filing have to stand together.
RSpec.describe Inclamo::Marketplaces::Poll do
  include_context 'with a connected OLX account'

  # So many chats nobody has written in since the account was connected.
  def quiet_chats(count)
    Array.new(count) { |n| olx_chat("chat-#{n}", olx_message("m-#{n}", now - 1.day - n.minutes, read: true), buyer: 5000 + n) }
  end

  it 'opens nothing for old unread chats, and one for the buyer who wrote a minute before' do
    25.times { |n| olx_chat("old-#{n}", olx_message("o-#{n}", now - 3.days - n.minutes)) }
    olx_chat('wrote', olx_message('w-1', now - 2.days, 'Old'), olx_message('w-2', now - 60, 'New'))

    poll
    2.times { poll_after }

    expect(told).to eq([%w[Old New]])
    expect(connection.threads.waiting).to be_empty
  end

  %i[latest newest oldest].each do |order|
    it "finds a new message in a chat far down the list, with the #{order} chat first" do
      olx_ways[:chats] = order
      chats = quiet_chats(120)
      poll
      chats[60][:messages] << olx_message('late', now + 30, 'Hello')

      3.times { poll_after }

      expect(told).to eq([['Text m-60', 'Hello']])
      expect(conversations.sole.contact.name).to eq('Buyer 5060')
    end
  end

  it 'goes on with a first reading that was broken off' do
    30.times { |n| olx_chat("chat-#{n}", olx_message("m-#{n}", n == 15 ? now - 5 : now - 1.day - n.minutes)) }
    olx_answers_for("/threads/#{olx_list[9][:uuid]}/messages", status: 429, headers: { 'Retry-After' => '60' })
    poll
    expect(connection.feeds.sole).to have_attributes(cursor: 'first 9', baseline_at: nil)

    olx_answers.clear
    poll_after(2.minutes)

    expect(connection.feeds.sole.baseline_at).to be_present
    expect(told).to eq([['Text m-15']])
    expect(connection.threads.count).to eq(30)
  end

  it 'says so while a new message is not shown, and files it once it is' do
    olx_ways[:message_paging] = :ignored
    chat = olx_chat('chat-a', *(0...49).map { |n| olx_message(n.to_s, now - 1.day + n, read: true) })
    poll
    chat[:messages] << olx_message('50', now + 30, 'Fiftieth')
    poll_after
    expect(told.sole.last).to eq('Fiftieth')

    chat[:messages] << olx_message('51', now + 90, 'Not shown')
    poll_after
    expect(chat('chat-a')).to be_waiting
    expect(connection.problem).to eq('dialog_unreadable')

    olx_ways[:message_paging] = :taken
    poll_after(2.minutes)
    expect(told.sole.last).to eq('Not shown')
    expect(connection.problem).to be_nil
  end

  # OLX's numbers may be a moment ahead of its messages, whatever it does with
  # an offset: `total` is the number it tells meanwhile.
  %i[taken ignored refused].each do |paging|
    describe "a message that is counted and not shown yet, with the offset #{paging}" do
      before { olx_ways[:message_paging] = paging }

      it 'comes in once it is shown, and the page says so until then' do
        poll
        chat = olx_chat('chat-a', olx_message('1', now + 30))
        poll_after
        chat.update(total: 2, unread: 2)
        poll_after
        expect(told).to eq([['Text 1']])
        expect(connection.problem).to eq('dialog_unreadable')

        chat[:messages] << olx_message('2', now + 100)
        poll_after(2.minutes)

        expect(told).to eq([['Text 1', 'Text 2']])
        expect(connection.problem).to be_nil
      end

      it 'does not go with one beside it that is shown, in a new chat and in one that is known' do
        olx_chat('known', olx_message('0', now - 2.days, read: true), olx_message('1', now - 1.day, read: true))
        poll
        olx_chat('new', olx_message('a', now + 20), total: 2, unread: 2)
        olx_chats.first[:messages] << olx_message('2', now + 20)
        olx_chats.first.update(total: 4, unread: 2)

        2.times { poll_after(2.minutes) }
        expect(told).to contain_exactly(['Text 0', 'Text 1', 'Text 2'], ['Text a'])
        expect(connection.problem).to eq('dialog_unreadable')

        olx_chats.first[:messages] << olx_message('3', now + 30)
        olx_chats.last[:messages] << olx_message('b', now + 30)
        poll_after(10.minutes)

        expect(told).to contain_exactly(['Text 0', 'Text 1', 'Text 2', 'Text 3'], ['Text a', 'Text b'])
        expect(connection.problem).to be_nil
      end

      it 'comes in also when it was written while the account was being connected' do
        chat = olx_chat('chat-a', olx_message('1', now - 3.days, read: true), total: 2, unread: 1)
        poll
        expect(told).to be_empty

        chat[:messages] << olx_message('2', now - 30)
        poll_after

        expect(told).to eq([['Text 1', 'Text 2']])
      end
    end
  end

  # Somebody took it back before it was read, and OLX goes on counting it.
  it 'does not wait for ever for a message OLX no longer has' do
    poll
    chat = olx_chat('chat-a', olx_message('1', now + 30))
    poll_after
    chat.update(total: 2, unread: 1)
    poll_after
    expect(connection.problem).to eq('dialog_unreadable')

    waited = Array.new(10) { poll_after(15.minutes).problem }.index(nil)

    expect(waited).to be_between(3, 6)
    chat.update(total: 3, unread: 2)[:messages] << olx_message('3', Time.current)
    poll_after
    expect(told).to eq([['Text 1', 'Text 3']])
    expect(connection.problem).to be_nil
  end

  describe 'a page of the list that never comes' do
    before do
      olx_ways[:chats] = :oldest
      quiet_chats(200)
    end

    def not_given(*offsets)
      allow(self).to receive(:olx_answer).and_wrap_original do |original, path, query|
        offsets.include?(query['offset'].to_i) && path == '/threads' ? { status: 500, body: '' } : original.call(path, query)
      end
    end

    it 'keeps back no message in the chats of the others, and is named after some rounds until it comes' do
      poll
      not_given(150)
      [60, 160].each { |place| olx_chats[place][:messages] << olx_message("late-#{place}", now + 30) }

      3.times { poll_after }
      expect(told).to eq([['Text m-60', 'Text late-60']])
      expect(connection).to have_attributes(problem: nil, last_success_at: Time.current)

      problems = Array.new(12) { poll_after.problem }
      expect(problems.uniq).to eq([nil, 'other'])

      allow(self).to receive(:olx_answer).and_call_original
      5.times { poll_after }
      expect(told).to eq([['Text m-60', 'Text late-60'], ['Text m-160', 'Text late-160']])
      expect(connection.problem).to be_nil
    end

    it 'does not hold up the first reading, and opens no old chat when it comes later' do
      olx_chats[5][:messages] << olx_message('late-5', now - 10)
      olx_chats[110][:messages] << olx_message('late-110', now - 10)
      olx_chats[120][:messages].first[:read] = false
      not_given(100)

      poll
      expect(told).to eq([['Text m-5', 'Text late-5']])
      expect(connection.feeds.sole).to have_attributes(baseline_at: be_present, failures: 0)

      allow(self).to receive(:olx_answer).and_call_original
      5.times { poll_after }

      expect(told).to eq([['Text m-5', 'Text late-5'], ['Text m-110', 'Text late-110']])
      expect(connection.threads.count).to eq(200)
      expect(connection.threads.waiting).to be_empty
    end
  end

  # OLX's list names the buyer's number, and does not say when he wrote last.
  describe 'a buyer who was erased' do
    def erased
      chat('chat-a')
    end

    before do
      poll
      olx_chat('chat-a', olx_message('1', now + 30))
      poll_after
    end

    it 'does not come back when the seller opens the chat in the app' do
      Inclamo::MarketplaceThread.forget!(connection.threads)
      olx_chats.sole[:messages].first[:read] = true

      3.times { poll_after }

      expect(erased).to have_attributes(buyer_id: nil, conversation_id: nil, waiting?: false, seen_marker: '1:0')
      expect(connection.problem).to be_nil
    end

    it 'does not come back with what he wrote before that, and does with what he writes after it' do
      olx_chats.sole[:messages] << olx_message('2', now + 70)
      travel(30.seconds)
      Inclamo::MarketplaceThread.forget!(connection.threads)

      2.times { poll_after }
      expect(erased).to have_attributes(buyer_id: nil, conversation_id: nil, waiting?: false, seen_marker: '2:2')
      expect(connection.problem).to be_nil

      olx_chats.sole[:messages] << olx_message('3', Time.current + 10)
      poll_after
      expect(erased).to have_attributes(buyer_id: '5100', subject_title: 'Advert 6100')
      expect(texts(erased.conversation)).to eq(['Text 3'])
    end
  end

  describe 'an account that is disconnected while a message waits' do
    # Seen, and not read: OLX does not give the messages of the chat.
    before do
      poll
      olx_chat('chat-a', olx_message('1', now + 30))
      poll_after
      olx_chats.sole[:messages] << olx_message('2', now + 100)
      olx_answers['/threads/chat-a/messages'] = { status: 500, body: '' }
      poll_after
      connection.disconnect!
      olx_answers.clear
    end

    # The seller signed in at OLX again.
    def signed_in_after(wait)
      travel(wait)
      olx_gives_access
      olx_answers_for('/users/me', status: 200, body: { data: { id: connection.external_account_id.delete_prefix('ua:'), name: 'A seller' } })
      access = Inclamo::Marketplaces::GrantedAccess.new(platform: 'olx', country: 'ua')
      Inclamo::Marketplaces::ReplaceCredentials.new(connection: connection, credentials: nil).save(access, access.check!('code-for-specs'))
      2.times { poll_after }
    end

    it 'has it after the next sign-in where it was written since the moment from which messages are new' do
      expect(chat('chat-a')).to be_waiting
      signed_in_after(30.seconds)

      expect(connection.started_at).to be < now + 100
      expect(told).to eq([['Text 1', 'Text 2']])
      expect(connection.problem).to be_nil
    end

    it 'has it as the past where it was written before' do
      signed_in_after(1.day)

      expect(told).to eq([['Text 1']])
      expect(connection.threads.waiting).to be_empty

      olx_chats.sole[:messages] << olx_message('3', Time.current + 10)
      poll_after
      expect(told).to eq([['Text 1', 'Text 2', 'Text 3']])
    end
  end

  # No conversation can be opened for it, and the page says that one was left out.
  it 'does not take a new message whose time cannot be read for one of the past' do
    olx_chat('chat-a', olx_message('1', now - 5.days, read: true), olx_message('2', now - 10, created_at: nil))

    poll
    expect(connection.problem).to eq('dialog_unreadable')
    2.times { poll_after(6.minutes) }

    expect(connection.problem).to eq('message_passed_over')
  end

  it 'does not lose the picture of a message to a block' do
    allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34'])
    poll
    path = '/threads/chat-a/messages/1/attachments/0'
    olx_chat('chat-a', olx_message('1', now + 30, 'With a picture', attachments: [{ name: 'lamp.png', url: "#{OlxChats::PARTNER}#{path}" }]))
    olx_answers[path] = olx_answers['/users/me'] = { status: 403, body: OlxChats::BLOCK_PAGE }
    poll_after
    expect(conversations).to be_empty
    expect(connection).to be_connected

    olx_answers.delete('/users/me')
    olx_answers[path] = { status: 200, body: Base64.decode64('iVBORw0KGgo='), headers: { 'Content-Type' => 'application/octet-stream' } }
    expect { poll_after(10.minutes) }.not_to change(olx_asked, :size)
    poll_after(25.minutes)

    expect(conversations.sole.messages.sole.attachments.sole.file.filename.to_s).to eq('lamp.png')
  end

  describe 'whose chat it is, and about what' do
    before { poll }

    it 'is one conversation for each advert, and one contact' do
      olx_chat('chat-a', olx_message('1', now + 10, 'About one'), buyer: 5101, advert: 6101)
      olx_chat('chat-b', olx_message('2', now + 20, 'About two'), buyer: 5101, advert: 6102)

      poll_after

      expect(told).to contain_exactly(['About one'], ['About two'])
      expect(conversations.map(&:contact_id).uniq.size).to eq(1)
      expect(%w[chat-a chat-b].map { |name| [chat(name).subject_title, texts(chat(name).conversation)] })
        .to eq([['Advert 6101', ['About one']], ['Advert 6102', ['About two']]])
    end

    it 'is no conversation where the seller asks about the advert of another' do
      olx_chat('chat-p', olx_message('1', now + 5, 'Is it for sale?', type: 'sent'), olx_message('2', now + 25, 'Yes'), advert: 6900)
      olx_answers_for('/adverts/6900', status: 404)

      2.times { poll_after }

      expect(conversations).to be_empty
      expect(connection.threads.waiting).to be_empty
    end

    it 'has what the seller answered in the app as a message of the shop' do
      chat = olx_chat('chat-a', olx_message('1', now + 10, 'Is it for sale?'))
      poll_after
      chat[:messages] << olx_message('2', now + 70, 'It is', type: 'sent')

      poll_after

      expect(conversations.sole.messages.order(:id).last).to have_attributes(message_type: 'outgoing', content: 'It is')
    end
  end

  it 'puts a message of the hour that comes twice after the one before it' do
    travel_to(Time.utc(2026, 10, 25, 0, 40))
    connection.update!(started_at: 1.hour.ago)
    poll
    chat = olx_chat('chat-a', olx_message('1', Time.utc(2026, 10, 25, 0, 50), 'First'))
    travel_to(Time.utc(2026, 10, 25, 0, 50, 30))
    poll
    chat[:messages] << olx_message('2', Time.utc(2026, 10, 25, 1, 10), 'Second')
    travel_to(Time.utc(2026, 10, 25, 1, 10, 30))
    poll

    expect(told).to eq([%w[First Second]])
    expect(conversations.sole.messages.maximum(:created_at)).to eq(Time.utc(2026, 10, 25, 1, 10))
  end

  it 'reads an account of a thousand chats page by page' do
    quiet_chats(1000)

    poll

    expect(connection.threads.count).to eq(1000)
    expect(olx_calls).to eq('/threads' => 21)
    expect(conversations).to be_empty
  end

  # The version before this one connected accounts and read none of their chats:
  # its list has been due since, and nobody asked for it.
  describe 'an account that was connected before its chats were read' do
    let(:connection) do
      create(:inclamo_marketplace_connection, :signed_in, :with_inbox, account: account, started_at: 3.days.ago, connected_at: 3.days.ago,
                                                                       credential_expires_at: 3.days.ago + 15.minutes).tap(&:make_feeds_due!)
    end

    def queued_readings
      clear_enqueued_jobs
      Inclamo::Marketplaces::Dispatch.call
      enqueued_jobs.select { |job| job['job_class'] == 'Inclamo::Marketplaces::PollJob' }
    end

    before do
      connection.feeds.update_all(next_poll_at: 3.days.ago)
      olx_chat('old', olx_message('1', now - 5.days, 'From before'), buyer: 5101)
      olx_chat('new', olx_message('2', now - 6.days, 'Is it for sale?', read: true), olx_message('3', now - 1.day, 'Hello?'), buyer: 5102)
      olx_chat('read', olx_message('4', now - 4.days, 'Thank you', read: true), buyer: 5103)
    end

    it 'has its first reading with this version, by an access that is renewed first' do
      allow(described_class).to receive(:call).and_call_original
      allow(Inclamo::Marketplaces::Adapters::Olx).to receive(:reading_not_built?).and_return(true)
      expect(queued_readings).to be_empty
      expect(connection.feeds.sole).to have_attributes(cursor: nil, baseline_at: nil, polled_at: nil)

      allow(Inclamo::Marketplaces::Adapters::Olx).to receive(:reading_not_built?).and_call_original
      renewed = olx_gives_access
      queued_readings
      perform_enqueued_jobs(only: Inclamo::Marketplaces::PollJob)

      expect(renewed).to have_been_requested.once
      expect(told).to eq([['Is it for sale?', 'Hello?']])
      expect(connection.reload).to be_connected.and(have_attributes(problem: nil))
      expect(connection.feeds.sole).to have_attributes(cursor: 'next 0', baseline_at: be_present)
      expect(connection.threads.pluck(:external_id)).to contain_exactly('old', 'new', 'read')
    end
  end

  describe 'an application that OLX does not take' do
    before do
      poll
      connection.update!(credential_expires_at: 1.minute.ago)
      olx_gives_access(status: 401, body: { error: 'invalid_client' })
      olx_chat('chat-a', olx_message('1', now + 30, 'Hello'))
    end

    it 'keeps the account connected and names the trouble, until OLX takes it again' do
      poll_after
      expect(connection).to be_connected.and(have_attributes(problem: 'application_refused', problem_at: now + 1.minute))
      expect(conversations).to be_empty

      olx_gives_access
      poll_after(15.minutes)

      expect(connection).to be_connected.and(have_attributes(problem: nil))
      expect(told).to eq([['Hello']])
    end
  end

  it 'names a 403 in JSON as a right that is missing: it is about the account' do
    olx_answers_for('/threads', status: 403)

    poll

    expect(connection).to be_connected.and(have_attributes(problem: 'right_missing', missing_right: nil, shut_out_until: nil))
  end

  # The limit is of the address, so the block is every account's.
  describe 'the block of our address' do
    let(:other) do
      create(:inclamo_marketplace_connection, :signed_in, :with_inbox, :with_feeds, account: account, credential_expires_at: 1.year.from_now)
    end

    before do
      [connection, other].each { |shop| poll(shop) }
      travel(1.minute)
      olx_chat('chat-a', olx_message('1', Time.current - 5, 'Hello'))
      olx_answers_for('/threads', status: 403, body: OlxChats::BLOCK_PAGE)
      poll
      olx_asked.clear
    end

    it 'stops every account for half an hour, stops none for good, and loses no message' do
      olx_answers.clear
      [connection, other].each { |shop| poll_after(13.minutes, shop: shop) }

      expect(olx_asked).to be_empty
      expect([connection, other]).to all(be_connected.and(have_attributes(problem: nil, shut_out_until: now + 31.minutes)))

      travel_to(now + 31.minutes)
      [connection, other].each { |shop| poll(shop) }

      expect([connection, other].map(&:shut_out_until)).to eq([nil, nil])
      expect([connection, other].map { |shop| shop.inbox.messages.pluck(:content) }).to eq([['Hello'], ['Hello']])
    end

    it 'does not ask for a new access either, and nobody has to sign in' do
      renewed = olx_gives_access
      other.update!(credential_expires_at: 1.minute.ago)

      poll_after(5.minutes, shop: other)

      expect(renewed).not_to have_been_requested
      expect(other).to be_connected
    end

    it 'is not made shorter for the tests outside their environment' do
      with_modified_env(INCLAMO_MARKETPLACE_OLX_PAUSE_SECONDS: '5') do
        OlxChats.forget_calls
        poll
        poll_after(10.seconds)
      end

      expect(olx_asked).to eq(['/threads?limit=50&offset=0'])
    end
  end
end
