# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/marketplace_conversations')

# Our own reply comes back with the next reading of the shop: it is not filed a
# second time, and nobody takes it for an answer given outside the helpdesk
# (capability marketplace-replies).
RSpec.describe Inclamo::Marketplaces::Sending::OwnReplies do
  include AiServiceStubs

  include_context 'with a dialog to answer'

  let(:errors) { Inclamo::Marketplaces::Error }

  # What the conversation holds after the buyer's question.
  def after_the_question
    shown.drop(1)
  end

  describe 'a reply of the AI agent' do
    let(:bot) { AgentBot.find(connect_ai_agent(account, [inbox]).agent_bot_id) }
    let(:message) { reply('Yes, it is', sender: bot) }

    before do
      message
      conversation.update!(status: :pending)
    end

    it 'is there once and leaves the conversation with the AI agent, however often it is read' do
      leave(message)
      3.times { poll_again }

      expect(after_the_question).to eq([['outgoing', 'Yes, it is']])
      expect(conversation.reload).to be_pending
      expect(thread.reload).not_to be_waiting
    end

    it 'is so also where the answer names it otherwise than the dialog, or not at all' do
      %i[other none].each_with_index do |names, n|
        sending.names = names
        one = n.zero? ? message : reply('And another', sender: bot)
        leave(one)
        poll_again
        expect(one.reload.source_id).to eq("m#{n + 2}")
      end

      expect(after_the_question.map(&:last)).to eq(['Yes, it is', 'And another'])
      expect(conversation.reload).to be_pending
    end

    it 'is so when it is read back before its answer comes' do
      sending.turns << ->(_id) { poll }

      leave(message)
      poll_again

      expect(after_the_question).to eq([['outgoing', 'Yes, it is']])
      expect(message).to have_attributes(status: 'sent', source_id: 'm2', external_error: nil)
      expect(conversation.reload).to be_pending
    end

    it 'is so when it is read back before a break of the connection, and nobody looks for it again' do
      sending.turns << lambda { |_id|
        poll
        raise errors::Timeout, 'test did not answer'
      }

      leave(message)

      expect(message).to have_attributes(status: 'sent', source_id: 'm2')
      expect(queued(Inclamo::Marketplaces::SettleJob)).to be_empty
      expect(conversation.reload).to be_pending
    end

    # Tried, and not here: the answer says that it is ours.
    it 'is so when a reading before its answer could not file it yet' do
      sending.turns << lambda { |id|
        market.mend(id, unreadable: true)
        poll
        market.mend(id)
      }

      leave(message)
      expect(message).to have_attributes(status: 'sent', source_id: 'm2', external_error: nil)

      travel(16.minutes)
      poll
      expect(after_the_question).to eq([['outgoing', 'Yes, it is']])
      expect(conversation.reload).to be_pending
      expect(thread.reload).not_to be_waiting
    end

    it 'waits for its answer where the platform shows it in other words' do
      sending.shows = ->(text) { "#{text} :)" }
      sending.turns << ->(_id) { poll }

      leave(message)
      travel(1.second)
      poll_again

      expect(after_the_question).to eq([['outgoing', 'Yes, it is']])
      expect(conversation.reload).to be_pending
    end

    it 'does not keep a real answer of the shop out' do
      leave(message)
      market.write('101:7', 'Yes, it is', author: :shop, at: 3.seconds.from_now)
      poll_again

      expect(after_the_question).to eq([['outgoing', 'Yes, it is'], ['outgoing', 'Yes, it is']])
      expect(conversation.reload).to be_open
    end
  end

  it 'comes back with each of its parts and files, and none is filed' do
    rules_of_the_market(split: true, text_limit: 20, file_types: ['image/png'], file_size: 1.megabyte, files_per_reply: nil)
    sending.names = :none
    message = reply('First sentence. Second sentence.')
    message.attachments.create!(account: account, file_type: :image,
                                file: { io: Rails.root.join('spec/assets/avatar.png').open, filename: 'photo.png', content_type: 'image/png' })
    leave(message)
    expect(arrived.size).to eq(3)

    poll_again

    expect(after_the_question.size).to eq(1)
    expect(message.reload.source_id).to eq('m4')
    expect(calls(:file)).to be_empty
  end

  it 'is known also where the platform shows it as a text nobody wrote' do
    sending.names = :none
    sending.author = :automatic
    message = leave(reply)

    poll_again

    expect(after_the_question).to eq([['outgoing', 'Yes, it is']])
    expect(message.reload.source_id).to eq('m2')
  end

  it 'is not taken for one that cannot be read' do
    sending.turns << errors::Timeout.new
    message = leave(reply)
    market.write('101:7', 'Yes, it is', author: :shop, unreadable: true)

    poll_again

    expect(message.reload.source_id).to be_nil
    expect(keys_of(message)).to eq([[1, 'pending', 1]])
  end

  it 'that nobody answered for is known once it can be read, though a reading has tried to file it' do
    sending.turns << lost
    message = leave(reply)
    market.mend('m2', unreadable: true)
    poll
    expect(thread.message_keys.tried.pluck(:external_id)).to eq(['m2'])

    market.mend('m2')
    travel(16.minutes)
    poll

    expect(after_the_question).to eq([['outgoing', 'Yes, it is']])
    expect(message.reload).to have_attributes(status: 'sent', source_id: 'm2', external_error: nil)
    expect(thread.reload).not_to be_waiting
  end

  # The platform had it when it answered: what comes later is somebody else's.
  it 'without a name is not known by what the shop writes minutes later' do
    sending.names = :none
    sending.shows = ->(text) { "#{text} :)" }
    message = leave(reply)
    travel(3.minutes)
    market.write('101:7', 'Yes, it is', author: :shop)

    poll

    expect(message.reload.source_id).to be_nil
    expect(after_the_question.last).to eq(['outgoing', 'Yes, it is'])
  end

  # The platform counts more than it shows: `short` is how many more.
  describe 'in a dialog the platform does not show whole' do
    before { market.short = 1 }

    it 'is all that is new, and the dialog is read' do
      leave(reply)
      poll_again
      expect(thread.reload).to have_attributes(waiting?: false, failures: 0)

      sending.turns << lost
      expect(settle(leave(reply('Another'))).source_id).to eq('m3')
      poll_again
      expect(thread.reload).to have_attributes(waiting?: false, failures: 0)
    end

    it 'does not stand for a message of the buyer that is not shown, also before its name is known' do
      sending.names = :none
      leave(reply)
      market.write('101:7', 'Not shown', at: 2.days.ago)
      market.short = 2

      poll_again

      expect(thread.reload).to have_attributes(waiting?: true, failures: 1)
      expect(shop.reload.problem).to eq('dialog_unreadable')
    end

    # While the first reading copies a picture, the look before a reply of the AI
    # agent files what the buyer has written since.
    it 'and what is filed while a reading is still at it are what the next one finds new' do
      bot = AgentBot.find(connect_ai_agent(account, [inbox]).agent_bot_id)
      answer = reply('Yes, it is', sender: bot)
      conversation.update!(status: :pending)
      market.files['photo.png'] = Rails.root.join('spec/assets/avatar.png').binread
      photo = Inclamo::Marketplaces::Values::RemoteFile.new(name: 'photo.png', content_type: 'image/png', size: nil, ref: 'photo.png')
      market.write('101:7', 'A picture', at: 2.seconds.ago, files: [photo])
      market.meanwhile[[:file, 'photo.png']] = lambda do
        market.write('101:7', 'And in blue?', at: 1.second.ago)
        leave(answer)
        market.short = 2
      end
      poll
      expect(answer.reload).to be_sent
      expect(thread.reload).to have_attributes(waiting?: false, failures: 0)

      poll_again

      expect(thread.reload).to have_attributes(waiting?: false, failures: 0)
      expect(shop.reload.problem).to be_nil
      expect(after_the_question.map(&:last)).to contain_exactly('Yes, it is', 'A picture', 'And in blue?')
    end

    # They came after the list that named the marker, and the next list counts them.
    it 'and what a reading shows beyond the number of the list are new again at the next one' do
      market.write('101:7', 'In the list', at: 2.seconds.ago)
      market.meanwhile[[:read, '101:7']] = -> { market.write('101:7', 'After it', at: 1.second.ago) }
      poll
      expect(after_the_question.map(&:last)).to eq(['In the list', 'After it'])

      poll_again

      expect(thread.reload).to have_attributes(waiting?: false, failures: 0)
    end

    it 'does not stand for one that is written after the dialog was read' do
      leave(reply)
      poll_again
      market.write('101:7', 'Not shown', at: 2.days.ago)

      poll_again

      expect(thread.reload).to be_waiting
    end
  end

  # Its time is then no more than when it was read.
  it 'may be any message the platform does not date, while its fate is open' do
    sending.turns << errors::Timeout.new
    keys = Inclamo::MarketplaceMessageKey.parts_of(leave(reply).id)
    dated = Inclamo::Marketplaces::Values::RemoteMessage.new(external_id: 'm9', author: :shop, text: 'In other words', label: nil, files: [],
                                                             written_at: 1.hour.from_now, edited_at: nil, delivery: nil, reason: nil, subject: nil)
    own = described_class.new(thread.reload, Inclamo::Marketplaces.adapter_class(shop.platform))

    expect(own.hidden_among?([dated.with(undated: true)], keys)).to be(true)
    expect(own.hidden_among?([dated], keys)).to be(false)
  end

  it 'does not hide what the buyer wrote before it' do
    market.write('101:7', 'And in blue?', at: 1.second.ago)
    leave(reply)

    poll_again

    expect(shown).to eq([['incoming', 'Is it in stock?'], ['incoming', 'And in blue?'], ['outgoing', 'Yes, it is']])
  end

  it 'is known by its id once it was read, and takes no other message for itself after that' do
    leave(reply)
    market.in_lists = true
    poll_again
    travel(5.seconds)

    market.write('101:7', 'Yes, it is', author: :shop)
    poll

    expect(after_the_question.size).to eq(2)
  end

  it 'opens no conversation for a buyer who was erased meanwhile' do
    leave(reply)
    Inclamo::MarketplaceThread.forget!(shop.threads)
    market.write('101:7', 'Hello again', at: 1.second.from_now)

    poll_again

    expect(shown.map(&:last)).to eq(['Hello again'])
  end

  it 'gives a name the platform answers for two parts of one reply to the first of them' do
    rules_of_the_market(split: true, text_limit: 20)
    allow(sending).to(receive(:take).and_wrap_original { |original, *args| original.call(*args).with(external_id: 'm2') })

    message = leave(reply('First sentence. Second sentence.'))

    expect(message).to have_attributes(status: 'sent', source_id: nil, external_error: nil)
    expect(Inclamo::MarketplaceMessageKey.parts_of(message.id).pluck(:kind, :external_id)).to eq([%w[sent m2], ['sent', nil]])
    poll_again
    expect(message.reload.source_id).to eq('m3')
  end

  it 'gives a name that two of its messages have to the first of them' do
    sending.names = :none
    first = leave(reply('One'))
    second = reply('Two')
    allow(sending).to receive(:take).and_wrap_original do |original, *args|
      original.call(*args).with(external_id: 'm2')
    end
    poll_again
    leave(second)

    expect(first.reload.source_id).to eq('m2')
    expect(second).to have_attributes(status: 'sent', source_id: nil)
    poll_again
    expect(second.reload.source_id).to eq('m3')
  end
end
