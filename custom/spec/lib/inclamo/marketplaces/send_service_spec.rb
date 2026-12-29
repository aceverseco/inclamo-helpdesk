# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_conversations')

# A reply of the team on its way to a marketplace (capability
# marketplace-replies): what leaves, what the team is shown, and what a second
# worker or Retry does. What becomes of a reply nobody answered for:
# settle_spec.rb.
RSpec.describe Inclamo::Marketplaces::SendService do
  include_context 'with a dialog to answer'

  let(:errors) { Inclamo::Marketplaces::Error }
  let(:photo) { { io: Rails.root.join('spec/assets/avatar.png').open, filename: 'photo.png', content_type: 'image/png' } }

  # A text that leaves in as many parts.
  def long(parts)
    rules_of_the_market(split: true, text_limit: 20)
    reply(%w[First Second Third Fourth].first(parts).map { |word| "#{word} sentence." }.join(' '))
  end

  it 'sends a reply once and shows it as sent' do
    message = leave(reply)

    expect(arrived).to eq(['Yes, it is'])
    expect(message).to have_attributes(status: 'sent', source_id: 'm2', external_error: nil)
    expect(keys_of(message)).to eq([[1, 'sent', 1]])
    leave(message)
    expect(arrived.size).to eq(1)
  end

  it 'reads nothing before a reply of a person, and sends no email instead' do
    allow(Messages::SendEmailNotificationService).to receive(:new)

    leave(reply)

    expect(calls).to eq([[:deliver, '101:7']])
    expect(Messages::SendEmailNotificationService).not_to have_received(:new)
  end

  it 'sends the text and then its files as one message of the helpdesk' do
    rules_of_the_market(file_types: ['image/png'], file_size: 1.megabyte, files_per_reply: nil)
    message = reply('Here it is')
    message.attachments.create!(account: account, file_type: :image, file: photo)

    leave(message)

    expect(arrived).to eq(['Here it is', ['photo.png']])
    expect(message).to have_attributes(status: 'sent', source_id: 'm3')
    expect(lines.count(&:outgoing?)).to eq(1)
  end

  describe 'a file that is not in the storage yet' do
    let(:message) do
      rules_of_the_market(file_types: ['image/png'], file_size: 1.megabyte, files_per_reply: nil)
      reply('Here it is').tap { |one| one.attachments.create!(account: account, file_type: :image, file: photo) }
    end
    let(:blob) { message.attachments.sole.file.blob }

    it 'is waited for, and the reply leaves whole once it is there' do
      bytes = blob.download
      blob.service.delete(blob.key)

      2.times { expect(leave(message)).to have_attributes(status: 'sent', source_id: nil, external_error: nil) }
      expect(calls).to be_empty
      expect(queued(SendReplyJob).last).to eq([[message.id], 1.second.from_now])

      blob.service.upload(blob.key, StringIO.new(bytes))
      expect(leave(message)).to have_attributes(status: 'sent', source_id: 'm3')
      expect(arrived).to eq(['Here it is', ['photo.png']])
    end

    it 'fails the reply when it does not come, and no part of it leaves' do
      blob.service.delete(blob.key)

      10.times { expect(leave(message)).to be_sent }

      expect(leave(message)).to have_attributes(status: 'failed', external_error: 'A file of this reply could not be read. Nothing was sent. Attach it again.')
      expect(calls).to be_empty
    end

    it 'is not waited for when the storage does not answer at all' do
      allow(ActiveStorage::Blob.service).to receive(:exist?).and_raise(Errno::ECONNREFUSED)
      allow(ActiveStorage::Blob.service).to receive(:download_chunk).and_raise(Errno::ECONNREFUSED)

      expect(leave(message)).to have_attributes(status: 'failed', external_error: start_with('The reply could not be sent to Test Market'))
      expect(calls).to be_empty
    end
  end

  it 'leaves a private note, a message of the buyer and one filed from the platform alone' do
    note = reply(private: true)
    market.write('101:7', 'Written in the cabinet', author: :shop)
    poll_again
    test_market.calls.clear

    [note, *lines].each { |message| leave(message) }

    expect(calls).to be_empty
    expect(lines).to all(have_attributes(failed?: false))
  end

  it 'tells of a change of the message once, as of any other channel' do
    message = reply
    told = events_of { leave(message) }

    expect(told.count('message.updated')).to eq(1)
  end

  it 'is written down as one that is to leave with the message itself, and no more once it has left' do
    promised = Inclamo::MarketplaceMessageKey.promised
    [reply(private: true), reply(source_id: 'm9')].each { |other| expect(promised.of_reply(other.id)).to be_empty }
    message = reply
    expect(promised.pluck(:chatwoot_message_id, :thread_id, :check_at)).to eq([[message.id, thread.id, 5.minutes.from_now]])

    leave(message)

    expect(promised).to be_empty
  end

  it 'is not lost when nobody can write down that it is to leave' do
    allow(Inclamo::MarketplaceMessageKey).to receive(:upsert).and_raise(ActiveRecord::InvalidForeignKey)

    expect(leave(reply)).to have_attributes(status: 'sent', source_id: 'm2')
  end

  describe 'a reply that cannot leave' do
    # What the message says after an attempt.
    def said(message)
      leave(message)
      expect(message).to be_failed
      message.external_error
    end

    it 'says so where the adapter of the platform cannot send yet' do
      allow(test_market).to receive(:replies_not_built?).and_return(true)

      expect(said(reply)).to start_with('Replies do not leave for Test Market')
      expect(calls).to be_empty
    end

    it "says so in the account's language, or in English" do
      shop.disconnect!
      account.update!(locale: 'uk')
      expect(said(reply)).to start_with('Магазин не підключено')
      account.update!(locale: 'fr')
      expect(said(reply)).to start_with('The shop is not connected')
      expect(calls).to be_empty
    end

    it 'says the same of a shop whose key was refused before' do
      shop.refuse!

      expect(said(reply)).to start_with('The shop is not connected')
      expect(calls).to be_empty
    end

    it 'has a dialog that is closed, unless the platform opens it again' do
      market.close('101:7')
      poll_again
      expect(said(reply)).to eq('The dialog is closed on Test Market.')

      allow(test_market).to receive(:reopens?).and_return(true)
      expect(leave(reply('Once more'))).to be_sent
      expect(arrived).to eq(['Once more'])
    end

    it 'belongs to a conversation the platform knows nothing of' do
      other = create(:conversation, account: account, inbox: inbox)
      message = Message.create!(account: account, inbox: inbox, conversation: other, message_type: :outgoing, content: 'Hello', sender: person)

      expect(said(message)).to start_with('This dialog is not found on Test Market')
    end

    it 'breaks a rule: no part of it leaves' do
      rules_of_the_market(split: true, text_limit: 20)
      expect(said(reply('It is in stock. See https://shop.example/1 for more.'))).to include('does not allow "https://shop.example/1"')
      expect(arrived).to be_empty
      expect(Inclamo::MarketplaceMessageKey.pending).to be_empty
    end
  end

  # What a platform may have against a reply, and what the team is told. In none
  # of these it took anything, so no key is left.
  {
    [:Unauthorized, []] => 'The shop is not connected',
    [:Forbidden, [nil, { right: :chat }]] => 'Test Market does not let this shop send messages',
    [:Throttled, ['429', { retry_after: 600 }]] => 'Test Market asks us to slow down, so the reply was not sent. Send it again in 10 min.',
    [:EgressBlocked, []] => 'Test Market asks us to slow down',
    [:OverBudget, []] => 'The helpdesk has used up the requests Test Market takes in a minute, so the reply was not sent.',
    [:Unreachable, []] => 'Test Market does not answer, so the reply was not sent',
    [:NotFound, []] => 'This dialog is not found on Test Market',
    [:ThreadClosed, []] => 'The dialog is closed on Test Market',
    [:Refused, [nil, { reason: 'Too many capital letters' }]] => 'Test Market refused the reply: Too many capital letters',
    [:Refused, [nil, { reason: :file_missing }]] => 'A file of this reply could not be read'
  }.each do |(name, (words, more)), sentence|
    it "leaves no key behind and says why after #{name}#{" with #{more}" if more}" do
      sending.turns << errors.const_get(name).new(words, **more.to_h)

      message = leave(reply)

      expect(message).to have_attributes(status: 'failed', external_error: start_with(sentence), source_id: nil)
      expect(keys_of(message)).to be_empty
      expect(queued(Inclamo::Marketplaces::SettleJob)).to be_empty
      shop.reload.update!(status: 'connected')
      expect(retry!(message)).to have_attributes(status: 'sent', external_error: nil, source_id: 'm2')
      expect(arrived.size).to eq(1)
    end
  end

  it 'stops the shop when its key is refused' do
    sending.turns << errors::Unauthorized.new('test answered 401')

    leave(reply)

    expect(shop.reload).not_to be_connected
  end

  # Whoever comes after a process that was killed has to find the key.
  it 'asks the platform nothing inside a transaction' do
    shop_for_a_call = Inclamo::Marketplaces::Sending::Shop.new(shop.id, test_market)

    Inclamo::MarketplaceConnection.transaction { expect { shop_for_a_call.ask(&:check) }.to raise_error(/inside a transaction/) }
  end

  it 'is within the calls of a minute, whatever the readings may ask' do
    allow(test_market).to receive(:requests_per_minute).and_return(0)

    expect(leave(reply)).to have_attributes(status: 'failed', external_error: start_with('The helpdesk has used up the requests Test Market takes'))
    expect(calls).to be_empty
  end

  describe 'a reply in several parts' do
    it 'leaves in its order and carries the id of the last' do
      message = leave(long(3))

      expect(arrived).to eq(['First sentence.', 'Second sentence.', 'Third sentence.'])
      expect(keys_of(message)).to eq([[3, 'sent', 1], [2, 'sent', 1], [1, 'sent', 1]])
      expect(message).to have_attributes(status: 'sent', source_id: 'm4')
    end

    it 'stops at a part that is refused, says how much arrived, and sends only the rest again' do
      sending.turns.push(nil, errors::Refused.new(nil, reason: 'Not this word'))

      message = leave(long(3))

      expect(arrived).to eq(['First sentence.'])
      expect(message).to have_attributes(status: 'failed', source_id: nil)
      expect(message.external_error).to eq('Test Market refused the reply: Not this word. 1 of 3 parts were sent. Sending again sends the rest.')
      expect(keys_of(message)).to eq([[3, 'sent', 1]])
      expect(retry!(message)).to have_attributes(status: 'sent', external_error: nil, source_id: 'm4')
      expect(arrived).to eq(['First sentence.', 'Second sentence.', 'Third sentence.'])
    end

    it 'stops when the key is refused in the middle, and goes on with another key' do
      sending.turns.push(nil, errors::Unauthorized.new('test answered 401'))
      message = leave(long(3))
      expect(message.external_error).to start_with('The shop is not connected').and end_with('1 of 3 parts were sent. Sending again sends the rest.')

      expect(retry!(message)).to be_failed
      expect(arrived.size).to eq(1)

      shop.reload.update!(status: 'connected')
      expect(retry!(message)).to be_sent
      expect(arrived).to eq(['First sentence.', 'Second sentence.', 'Third sentence.'])
    end

    it 'stops when the reply is deleted meanwhile, or its conversation' do
      message = long(3)
      sending.turns << ->(_id) { Message.find(message.id).update!(content: 'Deleted', content_attributes: { deleted: true }) }
      leave(message)
      expect(arrived).to eq(['First sentence.'])
      expect(message).to have_attributes(status: 'sent', content: 'Deleted')
      expect(keys_of(message)).to eq([[3, 'sent', 1]])

      other = long(2)
      sending.turns << ->(_id) { Conversation.find(other.conversation_id).destroy! }
      SendReplyJob.perform_now(other.id)
      expect(arrived.size).to eq(2)
      expect(Inclamo::MarketplaceMessageKey.pending).to be_empty
    end

    it 'stops when the inbox is deleted meanwhile' do
      message = long(2)
      sending.turns << ->(_id) { Inclamo::MarketplaceConnection.find(shop.id).destroy! }

      expect { SendReplyJob.perform_now(message.id) }.not_to raise_error
      expect(arrived.size).to eq(1)
    end

    it 'says of a file that cannot be read after the text has left what is there, and nothing that is not so' do
      rules_of_the_market(file_types: ['image/png'], file_size: 1.megabyte, files_per_reply: nil)
      sending.turns.push(nil, errors::Refused.new(nil, reason: :file_missing))
      message = reply('Here it is')
      message.attachments.create!(account: account, file_type: :image, file: photo)

      expect(leave(message).external_error).to eq('A file of this reply could not be read. 1 of 2 parts were sent. Send the rest as a new reply.')
    end

    it 'says so of every other reason too' do
      [errors::Throttled.new, errors::Unreachable.new, errors::Refused.new(nil, reason: :file_too_large),
       errors::Refused.new(nil, reason: :never_heard_of), errors::NotFound.new, NoMethodError.new].each do |error|
        sending.turns.push(nil, error)
        leave(long(2))
      end
      said = lines.filter_map(&:external_error)

      expect(said.size).to eq(5)
      expect(said).to all(include('1 of 2 parts were sent.'))
      expect(said.join).not_to match(/not sent|Nothing/)
    end

    it 'does not go on when the platform cuts texts otherwise than before' do
      sending.turns.push(nil, errors::Refused.new)
      message = leave(long(3))
      rules_of_the_market(text_limit: 35)

      expect(retry!(message)).to have_attributes(status: 'failed', external_error: start_with('A part of this reply was sent before'))
      expect(message.external_error).not_to include('parts were sent')
      expect(arrived.size).to eq(1)
    end

    it 'fails at Retry when nobody gives the dialog back' do
      sending.turns.push(nil, errors::Refused.new)
      message = leave(long(2))
      press_retry(message)
      Inclamo::Marketplaces::Sending::Turn.take(thread.id) { 101.times { leave(message) } }

      expect(message).to have_attributes(status: 'failed', external_error: start_with('The rest of the reply is not in the dialog'))
      expect(retry!(message)).to be_sent
      expect(arrived.size).to eq(2)
    end
  end

  # Of a reply whose fate is open nothing is said that would make it seem not to
  # be there, whatever keeps it from being looked for. That is named beside it.
  describe 'a reply nobody answered for' do
    let(:message) do
      market.failures[[:read, '101:7']] = errors::Unavailable.new
      sending.turns << lost
      settle(leave(reply)).tap { market.failures.clear }
    end

    not_connected = 'The shop is not connected. An administrator can connect it in Settings, Marketplaces. '
    {
      'the shop is disconnected' => [-> { shop.disconnect! }, not_connected],
      'the dialog is closed' => [-> { thread.update!(closed: true) }, 'The dialog is closed on Test Market. '],
      'the key is refused at the look' => [-> { market.failures[[:read, '101:7']] = errors::Unauthorized.new }, not_connected],
      'the platform asks to slow down' => [-> { market.failures[[:read, '101:7']] = errors::Throttled.new(retry_after: 600) },
                                           'Test Market asks us to slow down. Wait 10 min. '],
      'the platform does not answer' => [-> { market.failures[[:read, '101:7']] = errors::Unreachable.new },
                                         'Test Market does not answer. Wait a few minutes. '],
      'the platform answers nonsense' => [-> { market.failures[[:read, '101:7']] = errors::InvalidResponse.new }, ''],
      'a rule has changed' => [-> { rules_of_the_market(text_limit: 3) },
                               'Test Market takes only one message of up to 3 characters. '],
      'nobody gives the dialog back' => [-> { Redis::Alfred.set("inclamo:marketplace:again:turn:#{message.id}", 100) && turn_of_another }, '']
    }.each do |what, (happens, cause)|
      it "is still one we could not check when #{what}, and the reason names it" do
        expect(message.external_error).to start_with('We could not check')
        instance_exec(&happens)

        expect(retry!(message)).to have_attributes(status: 'failed', external_error: "#{cause}We could not check whether Test Market took " \
                                                                                     'the reply. Look there before sending again.')
        expect(arrived.size).to eq(1)
      end
    end

    def turn_of_another
      Inclamo::Marketplaces::Sending::Turn.new(thread.id).begin!
    end
  end

  describe "the platform's verdict" do
    it 'is waited for, and the message is shown as sent' do
      sending.turns << { state: :waiting }

      message = leave(reply)

      expect(message).to have_attributes(status: 'sent', source_id: 'm2')
      expect(queued(Inclamo::Marketplaces::SettleJob)).to eq([[[thread.id], 15.seconds.from_now]])
    end

    it 'may come with the answer: a blocked reply fails, and never leaves again as it is' do
      sending.turns << { state: :blocked, reason: 'Advertising' }
      message = leave(reply)
      expect(message).to have_attributes(status: 'failed', source_id: 'm2',
                                         external_error: 'Test Market blocked this reply: Advertising. Write a new text.')

      expect(retry!(message)).to have_attributes(status: 'failed', external_error: include('Advertising'))
      expect(arrived.size).to eq(1)
    end

    it 'stops the parts after a blocked one' do
      sending.turns << { state: :blocked, reason: :no_such_sentence }

      message = leave(long(3))

      expect(arrived.size).to eq(1)
      expect(message).to be_failed
      expect(message.external_error).not_to include('parts were sent')
      expect(retry!(message)).to be_failed
      expect(arrived.size).to eq(1)
    end
  end

  describe 'two replies of one dialog' do
    it 'do not overtake each other: the later waits for one that waits for its files' do
      first = reply('First')
      second = reply('Second')

      leave(second)
      expect(arrived).to be_empty
      expect(queued(SendReplyJob).last).to eq([[second.id], 1.second.from_now])

      leave(first)
      leave(second)
      expect(arrived).to eq(%w[First Second])
    end

    it 'do not wait long for one whose job never came, nor for one that was deleted' do
      reply('Lost')
      second = reply('Second')
      31.times { leave(second) && travel(1.second) }
      expect(arrived).to be_empty
      leave(second)
      expect(arrived).to eq(['Second'])

      reply('Deleted').update!(content_attributes: { deleted: true })
      third = reply('Third')
      2.times { leave(third) }
      expect(arrived).to eq(%w[Second Third])
    end

    it 'keep their order behind one that takes long' do
      first, second, third = %w[First Second Third].map { |text| reply(text) }
      sending.turns << lambda { |_id|
        32.times do
          travel(1.second)
          [third, second].each { |message| leave(message) }
        end
      }
      leave(first)
      [third, second, third].each { |message| leave(message) }

      expect(arrived).to eq(%w[First Second Third])
    end

    # A stop, or many jobs before them. The first has a file, so it is put off
    # for two seconds more, and may come after the second.
    describe 'whose jobs come late' do
      around { |example| with_sidekiq { example.run } }

      let!(:first) { reply('First') }
      let!(:second) { reply('Second') }

      %w[schedule retry].each do |set|
        it "keep it while the job of the first is in Sidekiq's #{set} set" do
          put_off(first, set: set)
          travel(40.seconds)
          2.times { leave(second) }
          expect(arrived).to be_empty

          take_from_sidekiq
          [first, second].each { |message| leave(message) }
          expect(arrived).to eq(%w[First Second])
        end
      end

      it 'keep it while the job of the first is in the queue' do
        put_in_queue(first)
        travel(40.seconds)
        2.times { leave(second) }

        expect(arrived).to be_empty
      end

      it 'keep it when the first one has come at last, and comes again' do
        travel(40.seconds)
        Inclamo::Marketplaces::Sending::Turn.take(thread.id) { leave(first) }
        travel(20.seconds)
        2.times { leave(second) }

        expect(arrived).to be_empty
      end

      it 'keep it when the first one has just come at last, and has not taken its turn yet' do
        turns = Inclamo::Marketplaces::Sending::Turn
        travel(40.seconds)
        allow(turns).to receive(:take).and_wrap_original do |take, *of, &block|
          allow(turns).to receive(:take).and_call_original
          2.times { leave(second) }
          expect(arrived).to be_empty
          take.call(*of, &block)
        end
        [first, second].each { |message| leave(message) }

        expect(arrived).to eq(%w[First Second])
      end

      it 'do not wait for a job that is to run much later, nor for one of another reply' do
        put_off(first, set: 'retry', at: 10.minutes.from_now)
        put_off(second, set: 'schedule')
        travel(40.seconds)
        2.times { leave(second) }

        expect(arrived).to eq(['Second'])
      end

      # It is in no set for a moment, and has not said yet that it is here.
      it 'keep it when the job of the first was taken out of the queue a moment ago' do
        travel(40.seconds)
        leave(second)
        expect(arrived).to be_empty

        [first, second].each { |message| leave(message) }
        expect(arrived).to eq(%w[First Second])
      end
    end

    it 'keep it also behind one that waits for its files for long' do
      first, second = %w[First Second].map { |text| reply(text) }
      thread.message_keys.promised.of_reply(first.id).update_all(created_at: 5.minutes.ago)
      12.times do
        travel(1.second)
        Inclamo::Marketplaces::Sending::Promise.renew!(thread, first.id)
        leave(second)
      end
      expect(arrived).to be_empty

      [first, second].each { |message| leave(message) }
      expect(arrived).to eq(%w[First Second])
    end

    it 'leave one at a time: who finds the dialog taken comes again' do
      message = reply
      Inclamo::Marketplaces::Sending::Turn.take(thread.id) do
        leave(message)
        expect(arrived).to be_empty
        expect(queued(SendReplyJob).last).to eq([[message.id], 1.second.from_now])
      end

      expect(leave(message).source_id).to eq('m2')
    end

    it 'fail in the end when nobody gives the dialog back' do
      message = reply
      Inclamo::Marketplaces::Sending::Turn.take(thread.id) { 101.times { leave(message) } }

      expect(message).to have_attributes(status: 'failed', external_error: start_with('The reply is not in the dialog'))
    end
  end

  describe 'something nobody thought of' do
    it 'fails the reply while nothing of it has left' do
      allow(Inclamo::Marketplaces::Outgoing).to receive(:prepare).and_raise(Errno::ECONNREFUSED)

      expect(leave(reply)).to have_attributes(status: 'failed', external_error: start_with('The reply could not be sent to Test Market'))
      expect(Inclamo::MarketplaceMessageKey.pending).to be_empty
    end

    it 'leaves a reply that may have arrived to whoever looks for it' do
      sending.turns << ->(_id) { raise NoMethodError, 'something of ours' }

      message = leave(reply)

      expect(message).to be_sent
      expect(settle(message)).to have_attributes(status: 'sent', source_id: 'm2')
      expect(arrived.size).to eq(1)
    end

    it 'sends nothing twice when Sidekiq runs a job again that failed at its end' do
      allow(Inclamo::Marketplaces::Settle).to receive(:later).and_raise(ActiveRecord::StatementInvalid)
      message = reply
      expect { SendReplyJob.perform_now(message.id) }.to raise_error(ActiveRecord::StatementInvalid)
      allow(Inclamo::Marketplaces::Settle).to receive(:later).and_call_original

      leave(message)

      expect(arrived.size).to eq(1)
      expect(message).to have_attributes(status: 'sent', source_id: 'm2')
    end
  end

  it 'does nothing for a job that comes after the reply was given up' do
    sending.turns << errors::Refused.new
    message = leave(reply)

    leave(message)

    expect(arrived).to be_empty
    expect(message).to be_failed
  end

  it 'says nothing of the reply or the key in the log' do
    lines = []
    allow(Rails.logger).to receive(:warn) { |line| lines << line }
    sending.turns.push(errors::Refused.new('test answered 400', reason: 'Yes, it is'), RuntimeError.new('Yes, it is'))

    leave(reply)
    leave(reply)

    expect(lines.size).to be >= 2
    expect(lines.join).not_to include('Yes, it is')
    expect(lines.join).not_to include(*shop.credentials.values)
  end
end
