# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/marketplace_conversations')

# A message that is here and was corrected on the platform afterwards: it gets
# the new text in its place, and nothing else follows from it.
RSpec.describe Inclamo::Marketplaces::Filing do
  include ActiveJob::TestHelper
  include AiServiceStubs

  include_context 'with a dialog to answer'

  let(:edited) { { 'inclamo_edited_on' => 'Test Market', 'inclamo_edited_at' => corrected_at.iso8601 } }
  let(:corrected_at) { Time.utc(2026, 12, 28, 10, 0, 30) }

  # The buyer's first message as it is now.
  def question
    lines.first
  end

  def key_of(message_id)
    Inclamo::MarketplaceMessageKey.find_by(external_id: message_id)
  end

  # The dialog is read once more, whatever was read of it.
  def read_anew
    shop.threads.update_all(read_marker: 'before')
    poll_again
  end

  # What Chatwoot's listeners are told of messages.
  def told(&)
    events_of(&).grep(/message/)
  end

  describe 'a buyer\'s message' do
    it 'has the new text and the time of the correction, and is where it was' do
      before = question.attributes.slice('id', 'created_at', 'sender_id', 'source_id', 'status')
      market.write('101:7', 'And a belt')
      poll_again
      market.correct('m1', 'Is it in stock in size 43?', at: corrected_at)

      expect(told { poll_again }).to eq(['message.updated'])

      expect(shown).to eq([['incoming', 'Is it in stock in size 43?'], ['incoming', 'And a belt']])
      expect(question).to have_attributes(before.merge('content_attributes' => edited, 'processed_message_content' => 'Is it in stock in size 43?'))
      expect(key_of('m1').edited_at).to eq(corrected_at)
      expect(dialog('101:7')).to have_attributes(waiting?: false, failures: 0)
    end

    it 'loses the translation of the text that is gone' do
      question.update!(translations: { 'uk' => 'Чи є в наявності?' }, translation_provider: 'google_translate', source_language: 'en')
      market.correct('m1', 'Size 43?', at: corrected_at)

      poll_again

      expect(question.content_attributes.compact_blank).to eq(edited)
    end

    it 'is corrected once for one time, and again for a later one' do
      market.correct('m1', 'Size 43?', at: corrected_at)
      poll_again
      question.update!(content: 'What the team made of it')

      expect(told { read_anew }).to be_empty
      expect(shown).to eq([['incoming', 'What the team made of it']])

      market.correct('m1', 'Size 44?', at: corrected_at + 1)
      poll_again
      expect(shown).to eq([['incoming', 'Size 44?']])
      expect(question.content_attributes['inclamo_edited_at']).to eq('2026-12-28T10:00:31Z')
    end

    it 'keeps its text where the new one is empty, and is not looked at each time' do
      [nil, '', "  \n"].each.with_index(1) do |text, n|
        market.correct('m1', text, at: corrected_at + n)
        expect(told { poll_again }).to be_empty
      end

      expect(question).to have_attributes(content: 'Is it in stock?', content_attributes: {})
      expect(key_of('m1').edited_at).to eq(corrected_at + 3)
    end

    it 'is not marked where the text is what it was, as with one that was corrected before it came in' do
      market.write('101:7', 'Corrected at once', edited_at: Time.current)
      expect(told { poll_again }).to eq(['message.created'])
      expect(key_of('m2').edited_at).to eq(1.minute.ago)
      # As an earlier version filed it.
      key_of('m2').update!(edited_at: nil)

      expect(told { read_anew }).to be_empty
      expect(lines.last.content_attributes).to eq({})
      expect(key_of('m2').edited_at).to be_present
    end

    it 'keeps what it says of a file that is not here' do
      file = Inclamo::Marketplaces::Values::RemoteFile.new(name: 'lamp.png', content_type: 'image/png', size: 4, ref: 'gone')
      market.write('101:7', 'This one', files: [file])
      poll_again
      about_the_file = '[File "lamp.png" could not be copied. See it on Test Market.]'
      expect(lines.last.content).to eq("This one\n#{about_the_file}")

      market.correct('m2', 'That one', at: corrected_at + 60)
      poll_again

      expect(lines.last.content).to eq("That one\n#{about_the_file}")
    end

    it 'is not brought back where the team deleted it, or the whole conversation' do
      question.update!(content: 'This message was deleted', content_attributes: { deleted: true })
      market.correct('m1', 'Size 43?', at: corrected_at)
      poll_again
      expect(question).to have_attributes(content: 'This message was deleted', content_attributes: { 'deleted' => true })

      conversation.destroy!
      market.correct('m1', 'Size 44?', at: corrected_at + 60)
      expect { poll_again }.not_to change(Message, :count)
      expect(dialog('101:7')).to have_attributes(conversation_id: nil, waiting?: false, failures: 0)
    end

    it 'is not brought back where the buyer was erased' do
      key = key_of('m1')
      Inclamo::MarketplaceThread.forget!(shop.threads)
      market.correct('m1', 'Size 43?', at: 1.minute.from_now)

      poll_again

      expect(key.reload.edited_at).to be_nil
      expect(dialog('101:7')).to have_attributes(conversation_id: nil, waiting?: false)
    end

    it 'has its new text whatever Chatwoot has against the message today' do
      stub_const('Limits', Limits.dup)
      allow(Limits).to receive(:conversation_message_per_minute_limit).and_return(0)
      market.correct('m1', 'Size 43?', at: corrected_at)

      poll_again

      expect(shown).to eq([['incoming', 'Size 43?']])
    end
  end

  it 'may be one of the past, which stays past' do
    shop.update!(started_at: Time.current)
    market.write('101:8', 'Long ago', at: 2.hours.ago)
    market.write('101:8', 'Good day again', at: 1.second.from_now)
    poll_again
    expect(shown('101:8')).to eq([['incoming', 'Long ago'], ['incoming', 'Good day again']])

    market.in_lists = true
    market.correct('m2', 'Not so long ago', at: Time.current)
    expect(told { poll_again }).to eq(['message.updated'])

    expect(shown('101:8')).to eq([['incoming', 'Not so long ago'], ['incoming', 'Good day again']])
    expect(lines('101:8').first).to have_attributes(created_at: Time.utc(2026, 12, 28, 8, 0, 10))
  end

  it 'is not one that was passed over: the line in its place stays' do
    market.write('101:7', nil, author: :system, unreadable: true)
    3.times do
      travel(6.minutes)
      poll
    end
    line = ['activity', '[One message could not be read. See it on Test Market.]']
    expect(shown.last).to eq(line)

    market.correct('m2', 'Now it can be read')
    market.mend('m2', author: :buyer)

    expect(told { poll_again }).to be_empty
    expect(shown.last).to eq(line)
    expect(dialog('101:7')).not_to be_waiting
  end

  it 'opens no resolved conversation, and calls nobody' do
    connect_ai_agent(account, [inbox])
    conversation.update!(assignee: person, agent_last_seen_at: Time.current)
    conversation.resolved!
    active_at = conversation.reload.last_activity_at
    market.correct('m1', 'Size 43?', at: corrected_at)

    perform_enqueued_jobs(only: EventDispatcherJob) { poll_again }

    expect(shown).to eq([['incoming', 'Size 43?']])
    expect(conversation.reload).to have_attributes(status: 'resolved', assignee: person, last_activity_at: active_at)
    expect(conversation.unread_incoming_messages).to be_empty
    expect(turns.call).to be_empty
  end

  it 'gives the AI agent no turn, only word of the change' do
    connect_ai_agent(account, [inbox])
    market.write('101:9', 'Is it in stock?')
    perform_enqueued_jobs(only: EventDispatcherJob) { poll_again }
    expect(turns.call.size).to eq(1)
    market.correct('m2', 'Size 43?')

    perform_enqueued_jobs(only: EventDispatcherJob) { poll_again }

    expect(turns.call.size).to eq(1)
    expect(conversation('101:9')).to be_pending
    changed = ai_calls.select { |call| call[:event] == 'message_updated' }
    expect(changed.map { |call| [call[:content], call[:content_attributes][:inclamo_edited_on]] }).to eq([['Size 43?', 'Test Market']])
  end

  it 'has the platform\'s name before it in a notice of the platform\'s own' do
    market.write('101:7', 'Order 77 is paid', author: :platform)
    poll_again
    expect(shown.last).to eq(['activity', 'Test Market: Order 77 is paid'])

    market.correct('m2', 'Order 77 is sent')
    poll_again
    expect(shown.last).to eq(['activity', 'Test Market: Order 77 is sent'])
  end

  describe 'a reply of ours that somebody corrected in the cabinet' do
    before { rules_of_the_market(split: true, file_types: ['image/png'], file_size: 1.megabyte, files_per_reply: nil) }

    it 'has the new text too' do
      message = leave(reply('Yes, it is'))
      market.correct('m2', 'No, it is not')

      poll_again

      expect(message.reload).to have_attributes(content: 'No, it is not', status: 'sent', source_id: 'm2',
                                                content_attributes: include('inclamo_edited_on' => 'Test Market'))
      expect(arrived).to eq(['Yes, it is'])
      expect(shown.size).to eq(2)
    end

    it 'is not marked where the platform only wrote it its own way' do
      sending.shows = ->(text) { "#{text} \n" }
      message = leave(reply('Yes,  it is'))
      market.correct('m2', "Yes, it\nis")

      expect(told { poll_again }).to be_empty
      expect(message.reload).to have_attributes(content: 'Yes,  it is', content_attributes: {})
      expect(told { poll_again }).to be_empty
    end

    it 'can still have its rest sent' do
      message = reply('Yes, it is')
      message.attachments.create!(account: account, file_type: :image,
                                  file: { io: StringIO.new("\x89PNG\r\n\x1A\n".b), filename: 'lamp.png', content_type: 'image/png' })
      sending.turns.push(nil, Inclamo::Marketplaces::Error::Refused.new('test refused', reason: 'Too dark'))
      expect(leave(message)).to be_failed
      market.correct('m2', 'Yes, this one')
      poll_again
      expect(message.reload).to have_attributes(content: 'Yes, this one', status: 'failed')

      expect(retry!(message)).to have_attributes(status: 'sent', external_error: nil)
      expect(arrived).to eq(['Yes, it is', ['lamp.png']])
    end

    it 'keeps its text where it left in several, says that it was changed, and is not looked at each time' do
      text = "#{'One. ' * 15}#{'Two. ' * 15}".strip
      message = leave(reply(text))
      message.update!(translations: { 'uk' => 'Один. Два.' })
      expect(arrived.size).to eq(2)

      market.correct('m3', 'Another', at: corrected_at)

      expect(told { poll_again }).to eq(['message.updated'])
      expect(message.reload).to have_attributes(content: text, status: 'sent',
                                                content_attributes: include(edited.merge('translations' => { 'uk' => 'Один. Два.' })))
      expect(thread.message_keys.sent.order(:external_id).pluck(:edited_at)).to eq([nil, corrected_at])
      expect(told { read_anew }).to be_empty
    end
  end

  describe 'which a list brings, and no reading would' do
    before do
      market.in_lists = true
      market.write('101:7', 'And a belt', at: 5.hours.from_now)
      travel(5.hours)
      poll_again
    end

    it 'is one from before the time a reading begins at' do
      market.correct('m1', 'Size 43?')

      poll_again

      expect(shown).to eq([['incoming', 'Size 43?'], ['incoming', 'And a belt']])
      expect(calls(:read)).to be_empty
    end

    it 'has its new text also in a shop that was connected again, whose dialogs are read one by one at first' do
      travel(2.hours)
      shop.update!(started_at: Time.current)
      market.correct('m1', 'Size 43?')

      poll_again

      expect(calls(:read).size).to eq(1)
      expect(shown.map(&:last)).to eq(['Size 43?', 'And a belt'])
    end

    it 'has its new text also where the dialog has to be read for another reason' do
      shop.threads.first.message_keys.create!(kind: 'received', external_id: 'm-tried', attempts: 1)
      market.correct('m1', 'Size 43?')

      poll_again

      expect(calls(:read).size).to eq(1)
      expect(shown.map(&:last)).to eq(['Size 43?', 'And a belt'])
    end

    it 'comes with the next list that has it where the process stopped before it was filed' do
      market.correct('m1', 'Size 43?')
      place = orders.reload.cursor
      market.meanwhile[[:list, 'orders']] = -> { shop.threads.update_all(read_after: 1.minute.from_now) }
      allow(described_class).to receive(:call).and_raise(Interrupt)
      expect { poll_again }.to raise_error(Interrupt)
      allow(described_class).to receive(:call).and_call_original
      # The next reading begins an hour before the last message: too late for this one.
      poll_again
      expect(dialog('101:7')).not_to be_waiting
      expect(shown.first.last).to eq('Is it in stock?')

      orders.reload.update!(cursor: place)
      poll_again
      expect(shown.first.last).to eq('Size 43?')
    end
  end
end
