# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_event_stubs')

RSpec.describe Webhooks::WhatsappEventsJob do
  include WhatsappEventStubs

  let(:account) { create(:account) }
  let!(:channel) { create_whatsapp_number(account: account) }
  let(:inbox) { channel.inbox }

  after { forget_whatsapp_locks }

  def run(*values, **)
    described_class.perform_now(whatsapp_event(*values, **))
  end

  def texts(of = inbox)
    of.messages.reorder(:id).pluck(:content)
  end

  def sent_message(source_id, status: :sent, **attributes)
    contact_inbox = inbox.contact_inboxes.first || create(:contact_inbox, inbox: inbox, source_id: WhatsappEventStubs::BUYER)
    conversation = create(:conversation, account: account, inbox: inbox, contact_inbox: contact_inbox, contact: contact_inbox.contact)
    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, source_id: source_id, status: status,
                     **attributes)
  end

  describe 'an event with several messages' do
    it "saves every one, in Meta's order, in one conversation for each customer" do
      other = '380999999999'
      run(whatsapp_value(channel, messages: [text_message('w1'), text_message('w2'), text_message('w3', from: other), text_message('w4')]),
          whatsapp_value(channel, messages: [text_message('w5')]))

      expect(inbox.messages.reorder(:id).pluck(:source_id)).to eq(%w[w1 w2 w3 w4 w5])
      expect(inbox.conversations.map { |conversation| [conversation.contact.name, conversation.messages.reorder(:id).pluck(:source_id)] })
        .to contain_exactly(['Buyer 4567', %w[w1 w2 w4 w5]], ['Buyer 9999', %w[w3]])
    end

    it 'saves a repeated event once' do
      2.times { run(whatsapp_value(channel, messages: [text_message('w1'), text_message('w2')])) }

      expect(texts).to eq(['Text of w1', 'Text of w2'])
    end

    it 'applies every status, and the messages beside them' do
      messages = %w[s1 s2].map { |id| sent_message(id) }
      run(whatsapp_value(channel, messages: [text_message('w1')], statuses: [{ id: 's1', status: 'delivered' }, { id: 's2', status: 'read' }]))

      expect(messages.map { |message| message.reload.status }).to eq(%w[delivered read])
      expect(texts).to include('Text of w1')
    end

    # The signature is checked with the secret of the first number only.
    it "takes nothing said about another shop's number" do
      foreign = create_whatsapp_number(phone_number: '+380440000002', phone_number_id: 'number-2')
      allow(Rails.logger).to receive(:warn)
      run(whatsapp_value(channel, messages: [text_message('w1')]), whatsapp_value(foreign, messages: [text_message('x1')]),
          whatsapp_value(channel, messages: [text_message('w2')]), phone_number: foreign.phone_number)

      expect(texts).to eq(['Text of w1', 'Text of w2'])
      expect(foreign.inbox.messages).to be_empty
      expect(Rails.logger).to have_received(:warn).with(/Ignored 1 part\(s\) of an event/)
    end

    it 'takes nothing when the event begins with an unknown number, whatever follows' do
      unknown = whatsapp_value(channel, messages: [text_message('w1')]).deep_merge(metadata: { phone_number_id: 'another' })
      run(unknown, whatsapp_value(channel, messages: [text_message('w2')]))

      expect(texts).to be_empty
    end

    it 'reads on when the event begins with news of another kind, for the number of the address' do
      run({ event: 'APPROVED', message_template_name: 'hello' }, whatsapp_value(channel, messages: [text_message('w1')]),
          phone_number: channel.phone_number)

      expect(texts).to eq(['Text of w1'])
    end

    it 'tries a message that failed again alone, and saves the others at once' do
      fault = true
      allow(Conversation).to receive(:create!).and_wrap_original do |create, *args|
        contact = Contact.find(args.first[:contact_id])
        raise ActiveRecord::StatementInvalid, 'gone' if fault && contact.name == 'Buyer 4567'

        create.call(*args)
      end
      event = whatsapp_event(whatsapp_value(channel, messages: [text_message('w1'), text_message('w2', from: '380999999999')]))

      expect { described_class.perform_now(event) }.to have_enqueued_job(described_class).once
      expect(texts).to eq(['Text of w2'])

      fault = false
      perform_enqueued_jobs(only: described_class)
      expect(texts).to eq(['Text of w2', 'Text of w1'])
    end

    it 'waits as a whole while another event of the same customer is worked on, so that nothing gets ahead' do
      key = format(Redis::Alfred::WHATSAPP_MESSAGE_MUTEX, inbox_id: inbox.id, sender_id: WhatsappEventStubs::BUYER)
      Redis::LockManager.new.lock(key, 30.seconds)
      event = whatsapp_event(whatsapp_value(channel, messages: [text_message('w1'), text_message('w2')]))

      expect { described_class.perform_now(event) }.to have_enqueued_job(described_class).with(event).once
      expect(texts).to be_empty

      Redis::LockManager.new.unlock(key)
      perform_enqueued_jobs(only: described_class)
      expect(texts).to eq(['Text of w1', 'Text of w2'])
    end
  end

  describe 'a failure Meta reports' do
    it 'is shown with its code and its title, without anything that looks like a secret' do
      message = sent_message('s1')
      run(whatsapp_value(channel, statuses: [failed_status('s1', title: "Locked #{channel.provider_config['api_key']}")]))

      expect(message.reload).to have_attributes(status: 'failed', external_error: '131031: Locked [FILTERED]')
    end

    it 'is not undone by a late sent, and is by a delivery' do
      message = sent_message('s1')
      run(whatsapp_value(channel, statuses: [failed_status('s1'), { id: 's1', status: 'sent' }]))
      expect(message.reload).to have_attributes(status: 'failed', external_error: '131031: Business Account locked')

      run(whatsapp_value(channel, statuses: [{ id: 's1', status: 'delivered' }]))
      expect(message.reload).to have_attributes(status: 'delivered', external_error: nil)
    end

    it 'is applied when it came before the message had its id' do
      message = sent_message(nil)
      event = whatsapp_event(whatsapp_value(channel, statuses: [failed_status('s1')]))
      expect { described_class.perform_now(event) }.to have_enqueued_job(described_class).with(event).at(a_value > 5.seconds.from_now)

      message.update!(source_id: 's1')
      perform_enqueued_jobs(only: described_class)
      expect(message.reload.status).to eq('failed')
    end

    it 'about a message that is not here is given up after three runs, without an error' do
      runs = 0
      allow(Whatsapp::IncomingMessageWhatsappCloudService).to receive(:new).and_wrap_original do |make, **args|
        runs += 1
        make.call(**args)
      end

      unknown = whatsapp_value(channel, statuses: [failed_status('unknown')])

      expect { perform_enqueued_jobs(only: described_class) { run(unknown) } }.not_to raise_error
      expect(runs).to eq(3)
    end

    # Whoever signs for a number may speak of its own messages only.
    it "about another shop's message changes nothing there" do
      foreign = create_whatsapp_number(phone_number: '+380440000002', phone_number_id: 'number-2')
      theirs = create(:message, account: foreign.account, inbox: foreign.inbox, message_type: :outgoing, source_id: 'theirs',
                                conversation: create(:conversation, account: foreign.account, inbox: foreign.inbox))
      ours = sent_message('ours')
      run(whatsapp_value(channel, statuses: [failed_status('theirs', title: 'by a stranger'), failed_status('ours')]))
      run(whatsapp_value(channel, statuses: [{ id: 'theirs', status: 'read' }]))

      expect(theirs.reload).to have_attributes(status: 'sent', external_error: nil)
      expect(ours.reload.status).to eq('failed')
    end

    it 'leaves other news about an unknown message alone' do
      expect { run(whatsapp_value(channel, statuses: [{ id: 'unknown', status: 'delivered' }])) }.not_to have_enqueued_job(described_class)
    end
  end

  it 'takes in nothing written in the WhatsApp Business app, alone or in a longer event' do
    echo = { from: channel.phone_number.delete('+'), to: WhatsappEventStubs::BUYER, id: 'e1', type: 'text', text: { body: 'From the phone' } }
    value = whatsapp_value(channel).merge(message_echoes: [echo])
    event = whatsapp_event(value, field: 'smb_message_echoes')
    described_class.perform_now(event)
    event[:entry] += whatsapp_event(whatsapp_value(channel, messages: [text_message('w1')]))[:entry]
    described_class.perform_now(event)

    expect(texts).to eq(['Text of w1'])
  end
end
