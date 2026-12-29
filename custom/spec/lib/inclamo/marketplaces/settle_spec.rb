# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_conversations')

# What becomes of a reply nobody answered for, or that the platform has not
# decided about: it is looked for in the dialog, and the team is told either
# way (capability marketplace-replies).
RSpec.describe Inclamo::Marketplaces::Settle do
  include_context 'with a dialog to answer'

  let(:errors) { Inclamo::Marketplaces::Error }
  let(:silence) { errors::Timeout.new('test did not answer') }
  let(:job) { Inclamo::Marketplaces::SettleJob }

  # A reply whose request got no answer; it arrived where `arrived` says so.
  def uncertain(arrived:, text: 'Yes, it is')
    sending.turns << (arrived ? [:lost, silence] : silence)
    leave(reply(text))
  end

  it 'finds a reply the platform took without an answer, and shows it as sent all along' do
    message = uncertain(arrived: true)
    expect(message).to have_attributes(status: 'sent', external_error: nil, source_id: nil)
    expect(keys_of(message)).to eq([[1, 'pending', 1]])
    expect(queued(job)).to eq([[[thread.id], 15.seconds.from_now]])

    settle(message)

    expect(message).to have_attributes(status: 'sent', external_error: nil, source_id: 'm2')
    expect(arrived).to eq(['Yes, it is'])
    expect(calls(:read).size).to eq(1)
  end

  it 'looks three times, further and further apart, and then says that the reply is not there' do
    message = uncertain(arrived: false)
    left_at = Time.current
    looks = []

    settle(message) do
      looks << (Time.current - left_at).round
      expect(message.reload).to be_sent if looks.size < 3
    end

    expect(looks).to eq([15, 45, 120])
    expect(message).to have_attributes(status: 'failed', external_error: 'The reply is not in the dialog on Test Market. You can send it again.')
    expect(thread.message_keys.where.not(check_at: nil)).to be_empty
  end

  it 'finds one that turns up only later, as long as it looks' do
    message = uncertain(arrived: false)
    sent_at = Time.current
    settle(message) do
      market.write('101:7', 'Yes, it is', author: :shop, at: sent_at) if thread.message_keys.uncertain.pick(:checks) == 2
    end

    expect(message).to have_attributes(status: 'sent', external_error: nil, source_id: 'm2')
  end

  it 'sends it once more only when a person asks for it, after another look' do
    message = settle(uncertain(arrived: false))
    test_market.calls.clear

    retry!(message)

    expect(calls.map(&:first)).to eq(%i[read deliver])
    expect(message).to have_attributes(status: 'sent', external_error: nil)
    expect(arrived.size).to eq(1)
    expect(keys_of(message)).to eq([[1, 'sent', 2]])
  end

  describe 'when it could not look' do
    before { market.failures[[:read, '101:7']] = errors::Unavailable.new('test answered 503') }

    it 'says that it does not know, and Retry looks before it sends' do
      message = settle(uncertain(arrived: true))
      expect(message).to have_attributes(status: 'failed', external_error: start_with('We could not check whether Test Market took the reply.'))

      expect(retry!(message)).to have_attributes(status: 'failed', external_error: start_with('We could not check'))
      expect(arrived.size).to eq(1)

      market.failures.clear
      expect(retry!(message)).to have_attributes(status: 'sent', external_error: nil, source_id: 'm2')
      expect(arrived.size).to eq(1)
    end

    it 'goes on looking when something nobody thought of stops the look of Retry' do
      message = settle(uncertain(arrived: true))
      market.failures[[:read, '101:7']] = NoMethodError.new('something of ours')
      expect(retry!(message)).to be_sent

      market.failures.clear
      expect(settle(message)).to have_attributes(status: 'sent', source_id: 'm2')
      expect(arrived.size).to eq(1)
    end

    it 'has the reply found by the next reading of the shop all the same' do
      message = settle(uncertain(arrived: true))
      market.failures.clear

      poll_again

      expect(message.reload).to have_attributes(status: 'sent', external_error: nil, source_id: 'm2')
      expect(shown.count { |_type, text| text == 'Yes, it is' }).to eq(1)
    end

    it 'goes by the last look, not by the ones before it' do
      message = uncertain(arrived: false)
      settle(message) { market.failures.clear if thread.message_keys.uncertain.pick(:checks) == 2 }

      expect(message.external_error).to start_with('The reply is not in the dialog')
    end
  end

  it 'takes nothing for certain from a dialog that is not shown whole' do
    market.short = true
    message = settle(uncertain(arrived: false))
    expect(message.external_error).to start_with('We could not check')

    expect(retry!(message)).to have_attributes(status: 'failed', external_error: start_with('We could not check'))
    expect(arrived).to be_empty

    # What it does show is there.
    market.write('101:7', 'Yes, it is', author: :shop, at: thread.message_keys.uncertain.pick(:created_at))
    expect(retry!(message)).to be_sent
    expect(arrived).to be_empty
  end

  # A platform may show a text, and more often a picture, otherwise than it was sent.
  describe 'a reply that is there in other words' do
    before { sending.shows = ->(text) { "#{text} :)" } }

    it 'is not called missing, and Retry does not send it a second time' do
      message = settle(uncertain(arrived: true))
      expect(message).to have_attributes(status: 'failed', external_error: start_with('We could not check whether Test Market took the reply.'))

      expect(retry!(message)).to have_attributes(status: 'failed', external_error: start_with('We could not check'))
      expect(arrived).to eq(['Yes, it is'])
    end

    it 'is so also once the reading of the shop has filed it as an answer given there' do
      message = uncertain(arrived: true)
      travel(31.seconds)
      poll
      expect(shown.last).to eq(['outgoing', 'Yes, it is :)'])

      expect(settle(message).external_error).to start_with('We could not check')
    end

    it 'is not taken for one that another reply is, that was there before, or that the buyer wrote' do
      market.write('101:7', 'We are open', author: :shop)
      poll
      leave(reply('Another'))
      message = uncertain(arrived: false)
      market.write('101:7', 'And in blue?')

      expect(settle(message).external_error).to start_with('The reply is not in the dialog')
    end
  end

  it 'asks for its looks also while the shop is held back in its readings' do
    message = uncertain(arrived: true)
    market.failures[:list] = errors::Throttled.new('test answered 429', retry_after: 900)
    travel(1.second)
    poll
    market.failures.clear
    expect(shop.feeds.pluck(:next_poll_at)).to all(be > 14.minutes.from_now)

    expect(settle(message).source_id).to eq('m2')
  end

  describe 'what other messages of the shop say of it' do
    it 'does not take an older one with the same words for it, unless the clocks may differ' do
      market.write('101:7', 'Yes, it is', author: :shop, at: 61.seconds.ago)
      expect(settle(uncertain(arrived: false))).to be_failed

      sending.clock = -59.seconds
      expect(settle(uncertain(arrived: true, text: 'Another'))).to be_sent
      expect(arrived).to eq(['Another'])
    end

    it 'does not take one of long after for it' do
      message = uncertain(arrived: false)
      settle(message)
      travel(11.minutes)
      market.write('101:7', 'Yes, it is', author: :shop)
      poll

      expect(message.reload).to be_failed
      expect(shown.last).to eq(['outgoing', 'Yes, it is'])
      expect(lines.size).to eq(3)
    end

    it 'takes one of some minutes after for it: the platform may have been slow' do
      message = settle(uncertain(arrived: false))
      sent_at = thread.message_keys.uncertain.pick(:created_at)
      market.write('101:7', 'Yes, it is', author: :shop, at: sent_at + 9.minutes)
      travel(10.minutes)
      poll

      expect(message.reload).to have_attributes(status: 'sent', external_error: nil, source_id: 'm2')
    end

    it 'does not take one of the buyer for it' do
      message = uncertain(arrived: false)
      market.write('101:7', 'Yes, it is')

      expect(settle(message)).to be_failed
    end

    it 'takes any author where the platform does not say who wrote' do
      allow(test_market).to receive(:author_roles?).and_return(false)
      sending.author = :platform

      expect(settle(uncertain(arrived: true))).to be_sent
    end

    it 'counts one message for one of two equal replies' do
      first = uncertain(arrived: true)
      travel(5.seconds)
      second = uncertain(arrived: false)
      settle(first)
      second.reload
      expect([first, second].map(&:status)).to eq(%w[sent failed])

      expect(retry!(second)).to be_sent
      expect(arrived.size).to eq(2)
      expect([first, second].map(&:source_id).uniq.size).to eq(2)
    end

    it 'takes the first of two equal messages, and the other is an answer given there' do
      message = uncertain(arrived: true)
      travel(5.seconds)
      market.write('101:7', 'Yes, it is', author: :shop)

      poll_again

      expect(message.reload.source_id).to eq('m2')
      expect(shown.drop(1)).to eq([['outgoing', 'Yes, it is'], ['outgoing', 'Yes, it is']])
    end

    # The reading comes between the platform's taking the second and its answer.
    it 'gives a message back to the equal reply the platform names it for' do
      first = uncertain(arrived: false)
      travel(5.seconds)
      sending.turns << lambda { |_id|
        poll
        expect(first.reload.source_id).to eq('m2')
      }

      second = leave(reply)

      expect(second).to have_attributes(status: 'sent', source_id: 'm2')
      expect(first.reload).to have_attributes(status: 'sent', source_id: nil)
      expect(queued(job).last).to eq([[thread.id], 15.seconds.from_now])
      expect(settle(first)).to have_attributes(status: 'failed', external_error: start_with('The reply is not in the dialog'))
      expect(second.reload).to have_attributes(status: 'sent', source_id: 'm2')
    end

    # So on a platform that looks at each message before it shows it.
    it 'gives it back also when the answer is only that somebody will decide' do
      first = uncertain(arrived: false)
      travel(5.seconds)
      sending.turns << { state: :waiting }
      allow(sending).to receive(:take).and_wrap_original do |take, *of|
        take.call(*of).tap { poll }
      end

      second = leave(reply)

      expect(second).to have_attributes(status: 'sent', source_id: 'm2')
      expect(first.reload).to have_attributes(status: 'sent', source_id: nil)
      market.mend('m2', delivery: :passed)
      expect(settle(first)).to have_attributes(status: 'failed', external_error: start_with('The reply is not in the dialog'))
      expect(second.reload).to have_attributes(status: 'delivered', source_id: 'm2')
    end

    it 'leaves the message of an equal reply that got its answer to that one' do
      first = uncertain(arrived: false)
      travel(5.seconds)
      sending.names = :none
      second = leave(reply)

      settle(first)

      expect(first).to have_attributes(status: 'failed', source_id: nil)
      expect(second.reload).to have_attributes(status: 'sent', source_id: 'm2')
    end
  end

  describe 'a shop that changes meanwhile' do
    it 'does not know while the shop is disconnected' do
      message = uncertain(arrived: true)
      shop.disconnect!

      expect(settle(message)).to have_attributes(status: 'failed', external_error: start_with('We could not check'))
    end

    it 'goes on once the shop is connected again, with another key' do
      message = uncertain(arrived: true)
      shop.disconnect!
      looks = 0
      settle(message) do
        shop.reload.update!(status: 'connected', credentials: { 'token' => 'another-key' }, credential_digest: 'another') if (looks += 1) == 1
      end

      expect(message).to have_attributes(status: 'sent', source_id: 'm2')
    end

    it 'stops the shop when its key is refused at a look' do
      message = uncertain(arrived: true)
      market.failures[[:read, '101:7']] = errors::Unauthorized.new('test answered 401')

      settle(message)

      expect(shop.reload).not_to be_connected
      expect(message.external_error).to start_with('We could not check')
    end
  end

  describe 'something deleted meanwhile' do
    it 'says nothing in a message that was deleted, and still knows it again' do
      message = uncertain(arrived: true)
      message.update!(content: 'Deleted', content_attributes: { deleted: true })

      expect(settle(message)).to have_attributes(status: 'sent', content: 'Deleted', external_error: nil)
      poll_again
      expect(shown).to eq([['incoming', 'Is it in stock?'], %w[outgoing Deleted]])
    end

    it 'opens no conversation with a reply whose conversation was deleted' do
      uncertain(arrived: true)
      conversation.destroy!
      expect { settle }.not_to raise_error

      poll_again

      expect(conversation).to be_nil
    end

    it 'does nothing for an inbox that was deleted' do
      uncertain(arrived: true)
      id = thread.id
      Inclamo::MarketplaceConnection.find(shop.id).destroy!

      expect { described_class.call(id) }.not_to raise_error
    end
  end

  describe 'a reply in several parts' do
    let(:message) do
      rules_of_the_market(split: true, text_limit: 20)
      reply('First sentence. Second sentence. Third sentence.')
    end

    it 'goes no further than a part nobody answered for, and says how much arrived' do
      sending.turns.push(nil, lost)
      leave(message)
      expect(keys_of(message)).to eq([[3, 'sent', 1], [2, 'pending', 1], [1, 'pending', 0]])

      settle(message)

      expect(message).to have_attributes(status: 'failed', external_error: '2 of 3 parts were sent. Sending again sends the rest.')
      expect(keys_of(message)).to eq([[3, 'sent', 1], [2, 'sent', 1]])
      expect(retry!(message)).to be_sent
      expect(arrived).to eq(['First sentence.', 'Second sentence.', 'Third sentence.'])
    end

    it 'says of a part that is not there how much is, and sends it and the rest again' do
      sending.turns.push(nil, silence)
      leave(message)

      settle(message)

      expect(message.external_error).to eq('The rest of the reply is not in the dialog on Test Market. ' \
                                           '1 of 3 parts were sent. Sending again sends the rest.')
      expect(retry!(message)).to have_attributes(status: 'sent', external_error: nil)
      expect(arrived).to eq(['First sentence.', 'Second sentence.', 'Third sentence.'])
    end

    # The next part begins to leave while the dialog is read for the one before.
    it 'is not decided about by a look for another part of it' do
      sending.turns.push(nil, silence)
      leave(message)
      second, third = thread.message_keys.pending.order(part: :desc).to_a
      thread.message_keys.pending.update_all(checks: 2, check_at: 1.second.from_now)
      market.meanwhile[[:read, '101:7']] = -> { [second, third].each { |key| key.update!(attempts: 2) } }
      third.update!(attempts: 0)

      described_class.call(thread.id)

      expect(message.reload).to be_sent
      expect(keys_of(message)).to eq([[3, 'sent', 1], [2, 'pending', 2], [1, 'pending', 2]])
    end

    it 'says more has arrived when a part is found after the reply was given up' do
      sending.turns.push(nil, lost)
      leave(message)
      market.failures[[:read, '101:7']] = errors::Unavailable.new
      settle(message)
      expect(message.external_error).to start_with('We could not check').and end_with('1 of 3 parts were sent. Sending again sends the rest.')

      market.failures.clear
      poll_again

      expect(message.reload.external_error).to eq('2 of 3 parts were sent. Sending again sends the rest.')
    end
  end

  describe "the platform's verdict" do
    before { allow(test_market).to receive(:settle_after).and_return([15, 45, 120, 300]) }

    def waiting
      sending.turns << { state: :waiting }
      leave(reply)
    end

    it 'makes the message delivered when it passes' do
      message = waiting
      settle(message) { market.mend('m2', delivery: :passed) }

      expect(message).to have_attributes(status: 'delivered', external_error: nil)
      expect(calls(:read).size).to eq(2)
      expect(thread.message_keys.sent.pick(:delivery)).to eq('passed')
    end

    it 'fails the message when it is blocked, with the reason, and Retry does not send it again' do
      message = waiting
      market.mend('m2', delivery: :blocked, reason: 'Advertising')

      settle(message)

      expect(message).to have_attributes(status: 'failed', source_id: 'm2',
                                         external_error: 'Test Market blocked this reply: Advertising. Write a new text.')
      expect(retry!(message)).to be_failed
      expect(arrived.size).to eq(1)
    end

    describe 'that comes when the conversation is no longer open' do
      def blocked(message = waiting, status: :resolved, **fields)
        conversation.update!(status: status, assignee: person, **fields)
        market.mend('m2', delivery: :blocked, reason: 'Advertising')
        settle(message)
      end

      it 'opens a resolved one for the team, with the same assignee' do
        message = blocked

        expect(message).to have_attributes(status: 'failed', external_error: include('Advertising'))
        expect(conversation.reload).to have_attributes(status: 'open', assignee: person, waiting_since: be_present)
      end

      it 'opens it once: what is known already opens nothing' do
        message = blocked
        conversation.reload.update!(status: :resolved)
        market.write('101:7', 'We called you.', author: :shop)
        poll_again
        Inclamo::Marketplaces::Sending::Outcome.new(thread, message.id, test_market).known!

        expect(conversation.reload).to be_resolved
        expect(retry!(message)).to be_failed
        expect(conversation.reload).to be_resolved
      end

      it 'opens it for a reply that had failed for another reason, once the platform blocks what it took' do
        rules_of_the_market(split: true, text_limit: 20)
        sending.turns << { state: :waiting } << errors::Refused.new('Too many')
        message = leave(reply('First sentence. Second sentence.'))
        expect(message).to have_attributes(status: 'failed', external_error: include('1 of 2 parts were sent'))

        expect(blocked(message).external_error).to eq('Test Market blocked this reply: Advertising. Write a new text.')
        expect(conversation.reload).to be_open
      end

      it 'leaves a snoozed one its time, and an open one as it is' do
        until_then = 1.day.from_now
        blocked(status: :snoozed, snoozed_until: until_then)
        expect(conversation.reload).to have_attributes(status: 'snoozed', snoozed_until: until_then)

        market.write('101:7', 'And the price?')
        poll_again
        expect(conversation.reload).to be_open
        sending.turns << { state: :blocked, reason: 'Advertising' }
        expect { leave(reply) }.not_to(change { conversation.reload.attributes.slice('status', 'assignee_id', 'snoozed_until') })
      end

      it 'leaves one closed that was closed with its buyer blocked' do
        message = waiting
        conversation.mute!

        expect(blocked(message)).to be_failed
        expect(conversation.reload).to be_resolved
      end

      it 'opens nothing when the reply passes' do
        message = waiting
        conversation.update!(status: :resolved)
        market.mend('m2', delivery: :passed)

        expect(settle(message)).to be_delivered
        expect(conversation.reload).to be_resolved
      end
    end

    describe 'about one part of a reply in two' do
      before { rules_of_the_market(split: true, text_limit: 20) }

      let(:message) do
        sending.turns << { state: :waiting } << { state: :waiting }
        leave(reply('First sentence. Second sentence.'))
      end

      { 'the first' => 'm2', 'the last' => 'm3' }.each do |which, blocked|
        it "fails the whole reply when it blocks #{which}, and Retry sends neither" do
          expect(message).to be_sent
          %w[m2 m3].each { |id| market.mend(id, delivery: id == blocked ? :blocked : :passed, reason: ('Advertising' if id == blocked)) }

          expect(settle(message)).to have_attributes(status: 'failed', external_error: 'Test Market blocked this reply: Advertising. Write a new text.')
          expect(retry!(message)).to have_attributes(status: 'failed', external_error: include('Write a new text.'))
          expect(arrived).to eq(['First sentence.', 'Second sentence.'])
        end
      end
    end

    it 'is asked for until the last time, and then left, which the log says' do
      message = waiting
      left_at = Time.current
      looks = []
      allow(Rails.logger).to receive(:info)

      settle(message) { looks << (Time.current - left_at).round }

      expect(looks).to eq([15, 45, 120, 300])
      expect(message).to have_attributes(status: 'sent', external_error: nil)
      expect(Rails.logger).to have_received(:info)
        .with("[inclamo] test has not decided about message #{message.id} in dialog #{thread.id}: not asked again").once
    end

    it 'may be read with the messages of the shop, also after the last look' do
      message = settle(waiting)
      market.mend('m2', delivery: :blocked, reason: 'Advertising')
      market.write('101:7', 'And the price?')

      poll_again

      expect(message.reload).to have_attributes(status: 'failed', external_error: include('Advertising'))
    end

    it 'is that of its own message, also while the shop writes the same there' do
      message = waiting
      travel(5.seconds)
      market.write('101:7', 'Yes, it is', author: :shop)

      poll_again

      expect(thread.message_keys.sent.pluck(:chatwoot_message_id, :external_id)).to eq([[message.id, 'm2']])
      expect(shown.size).to eq(3)
    end

    it 'is not known better by a look that failed' do
      message = waiting
      market.failures[[:read, '101:7']] = errors::Unavailable.new

      expect(settle(message)).to have_attributes(status: 'sent', external_error: nil)
    end
  end

  # The process may be killed, and Sidekiq then forgets its job.
  describe 'a reply whose process was killed' do
    let(:killed) { Class.new(Exception) } # rubocop:disable Lint/InheritException

    def kill_at(object, method)
      allow(object).to receive(method).and_raise(killed)
      message = reply
      expect { leave(message) }.to raise_error(killed)
      allow(object).to receive(method).and_call_original
      message
    end

    it 'is found where the platform took it, after its key was written' do
      sending.turns << ->(_id) { raise killed }
      message = reply
      expect { leave(message) }.to raise_error(killed)
      expect(keys_of(message)).to eq([[1, 'pending', 1]])

      expect(settle(message)).to have_attributes(status: 'sent', source_id: 'm2')
    end

    # Nobody runs the job again: Sidekiq has forgotten it.
    it 'is shown as failed where nothing of it was written down but that it was to leave' do
      message = kill_at(Inclamo::Marketplaces::Sending::Turn, :new)
      expect(keys_of(message)).to be_empty

      dispatch_after(5.minutes)
      expect(message.reload).to be_sent

      dispatch_after(30.seconds)
      expect(message.reload).to have_attributes(status: 'failed',
                                                external_error: 'The reply is not in the dialog on Test Market. You can send it again.')
      expect(calls).to be_empty
      expect(retry!(message)).to have_attributes(status: 'sent', source_id: 'm2')
      dispatch_after(6.minutes)
      expect(message.reload).to be_sent
    end

    it 'is shown as failed also where it stopped before the job was queued' do
      message = reply

      dispatch_after(6.minutes)

      expect(message.reload).to have_attributes(status: 'failed', external_error: start_with('The reply is not in the dialog'))
    end

    it 'says how much of it is there when that was at Retry' do
      rules_of_the_market(split: true, text_limit: 20)
      sending.turns.push(nil, errors::Refused.new)
      message = leave(reply('First sentence. Second sentence.'))
      press_retry(message)
      expect(message.reload).to have_attributes(status: 'sent', external_error: nil)

      dispatch_after(6.minutes)

      expect(message.reload).to have_attributes(status: 'failed', external_error: 'The rest of the reply is not in the dialog on Test Market. ' \
                                                                                  '1 of 2 parts were sent. Sending again sends the rest.')
      expect(retry!(message)).to be_sent
      expect(arrived).to eq(['First sentence.', 'Second sentence.'])
    end

    it 'does not say that it is not there when that was at Retry of one nobody answered for' do
      market.failures[[:read, '101:7']] = errors::Unavailable.new
      message = settle(uncertain(arrived: true))
      press_retry(message)

      dispatch_after(6.minutes)

      expect(message.reload).to have_attributes(status: 'failed', external_error: start_with('We could not check'))
    end

    it 'is not given up while the queue is so far behind that its job may be in it' do
      message = reply
      queue = instance_double(Sidekiq::Queue, latency: 90, to_a: [])
      allow(Sidekiq::Queue).to receive(:new).with('high').and_return(queue)

      dispatch_after(6.minutes)
      expect(message.reload).to be_sent

      allow(queue).to receive(:latency).and_return(2)
      dispatch_after(30.seconds)
      expect(message.reload).to be_failed
    end

    # After a stop: the queue is short, and the job is put off, as that of a reply
    # with a file is, until Sidekiq looks there.
    it 'is not given up while Sidekiq has its job, wherever that is' do
      with_sidekiq do
        in_schedule, in_retry, in_queue, lost = Array.new(4) { |n| reply("Reply #{n}") }
        put_off(in_retry, set: 'retry')
        put_off(in_schedule, set: 'schedule')
        travel(6.minutes)
        put_in_queue(in_queue)

        dispatch_after(1.second)

        expect([in_schedule, in_retry, in_queue, lost].map { |one| one.reload.status }).to eq(%w[sent sent sent failed])
        take_from_sidekiq
        dispatch_after(30.seconds)
        expect([in_schedule, in_retry, in_queue].map { |one| one.reload.status }).to eq(%w[failed failed failed])
      end
    end

    it 'is not given up while its job comes again and again' do
      message = reply
      Inclamo::Marketplaces::Sending::Turn.take(thread.id) do
        7.times do
          travel(1.minute)
          leave(message)
        end
      end

      dispatch_after(1.minute)
      expect(message.reload).to be_sent
      expect(leave(message).source_id).to eq('m2')
    end

    it 'is shown as failed where it had not begun to leave' do
      message = reply
      allow(sending).to receive(:take).and_raise(killed)
      allow_any_instance_of(Inclamo::Marketplaces::Sending::Parts).to receive(:begin!).and_raise(killed) # rubocop:disable RSpec/AnyInstance
      expect { leave(message) }.to raise_error(killed)
      expect(keys_of(message)).to eq([[1, 'pending', 0]])

      expect(settle(message)).to have_attributes(status: 'failed', external_error: start_with('The reply is not in the dialog'))
      expect(calls(:read)).to be_empty
    end

    it 'is looked for by the dispatcher, a little after its time' do
      message = uncertain(arrived: true)
      clear = -> { ActiveJob::Base.queue_adapter.enqueued_jobs.clear }

      travel(30.seconds)
      clear.call
      Inclamo::Marketplaces::DispatchJob.perform_now
      expect(queued(job)).to be_empty

      travel(6.seconds)
      Inclamo::Marketplaces::DispatchJob.perform_now
      expect(queued(job)).to eq([[[thread.id], nil]])
      job.perform_now(thread.id)
      expect(message.reload.source_id).to eq('m2')
    end
  end

  it 'leaves the dialog alone while somebody has its turn, and comes back by the dispatcher' do
    message = uncertain(arrived: true)
    travel(1.minute)
    test_market.calls.clear

    Inclamo::Marketplaces::Sending::Turn.take(thread.id) { described_class.call(thread.id) }
    expect(calls).to be_empty

    described_class.call(thread.id)
    expect(message.reload.source_id).to eq('m2')
  end

  it 'does nothing before the time of a look, and queues no other job for it' do
    uncertain(arrived: true)
    ActiveJob::Base.queue_adapter.enqueued_jobs.clear
    test_market.calls.clear

    described_class.call(thread.id)

    expect(calls).to be_empty
    expect(queued(job)).to be_empty
  end

  it 'does not let a job that comes a second time send it again before all looks are over' do
    message = uncertain(arrived: false)
    test_market.calls.clear

    leave(message)

    expect(calls).to be_empty
    expect(message).to be_sent
    expect(settle(message)).to be_failed
  end
end
