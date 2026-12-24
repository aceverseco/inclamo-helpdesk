# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_event_stubs')

# What a customer sends and the helpdesk cannot take as it is stays visible.
RSpec.describe Whatsapp::IncomingMessageWhatsappCloudService do
  include WhatsappEventStubs

  let(:account) { create(:account) }
  let!(:channel) { create_whatsapp_number(account: account) }
  let(:inbox) { channel.inbox }
  let(:media) { "#{WhatsappEventStubs::GRAPH}/v13.0/media-1" }
  let(:file) { 'https://files.example.com/photo' }

  after { forget_whatsapp_locks }

  def receive_message(type, body = nil, contacts: nil, **more)
    sent = { from: WhatsappEventStubs::BUYER, id: 'w1', timestamp: '1766500000', type: type.to_s, **more }.merge(type => body).compact
    event = whatsapp_event(whatsapp_value(channel, messages: [sent], contacts: contacts))
    described_class.new(inbox: channel.inbox, params: event).perform
  end

  # Read anew each time: some examples go through several messages.
  def message
    Message.where(inbox: inbox).sole
  end

  def words(key, locale: :en, **)
    I18n.t("inclamo.whatsapp_cloud.incoming.#{key}", locale: locale, **)
  end

  def stub_file(status: 200, body: 'bytes')
    stub_request(:get, media).to_return(status: 200, body: { url: file }.to_json, headers: WhatsappEventStubs::JSON_HEADERS)
    stub_request(:get, file).to_return(status: status, body: body, headers: { 'Content-Type' => 'image/png' })
  end

  describe 'a photo or file' do
    it 'is saved with the message' do
      stub_file
      receive_message(:image, { id: 'media-1', caption: 'Broken' })

      expect(message).to have_attributes(content: 'Broken', attachments: [have_attributes(file_type: 'image')])
    end

    it 'leaves the message with its caption and a sentence, whatever goes wrong with it' do
      token = channel.provider_config['api_key']
      logged = []
      allow(Rails.logger).to receive(:warn) { |text| logged << text }
      faults = [
        -> { stub_request(:get, media).to_return(status: 401) },
        -> { stub_request(:get, media).to_return(status: 404) },
        -> { stub_request(:get, media).to_return(status: 200, body: '<html>', headers: WhatsappEventStubs::JSON_HEADERS) },
        -> { stub_request(:get, media).to_timeout },
        -> { stub_request(:get, media).to_raise(Errno::ECONNRESET.new("by #{token}")) },
        -> { stub_file(status: 500) },
        -> { stub_file && stub_request(:get, file).to_timeout }
      ]

      faults.each do |fault|
        fault.call
        receive_message(:image, { id: 'media-1', caption: 'Broken' })
        expect(message).to have_attributes(content: "Broken\n\n#{words('file_unavailable')}", attachments: [], content_attributes: {})
        message.destroy!
        forget_whatsapp_locks
      end
      expect(logged).to include(/was not loaded: Errno::ECONNRESET .*by \[FILTERED\]/)
      # The refused token still counts towards asking for a new one.
      expect(channel.authorization_error_count).to eq(1)
    end

    it "says so without a caption too, in the account's language" do
      account.update!(locale: 'uk')
      stub_request(:get, media).to_return(status: 404)
      receive_message(:document, { id: 'media-1', filename: 'invoice.pdf' })

      expect(message.content).to eq(words('file_unavailable', locale: :uk))
    end
  end

  describe 'a message nobody can show' do
    let(:errors) { [{ code: 131_051, title: 'Message type unknown' }] }

    it 'keeps its caption when Meta marks a file with errors' do
      receive_message(:image, { id: 'media-1', caption: 'Broken' }, errors: errors)

      expect(message.content).to eq("Broken\n\n#{words('file_unavailable')}")
    end

    it 'keeps its text when Meta marks a text with errors' do
      receive_message(:text, { body: 'Hello' }, errors: errors)

      expect(message.content).to eq("Hello\n\n#{words('unavailable')}")
    end

    it 'leaves nothing secret of what Meta says about it in the log' do
      token = channel.provider_config['api_key']
      allow(Rails.logger).to receive(:warn)
      receive_message(:unsupported, nil, errors: [{ code: 131_051, title: "Type unknown to #{token}" }])

      expect(message.content).to eq(words('unavailable'))
      expect(Rails.logger).to have_received(:warn)
        .with("[WHATSAPP] Meta did not pass on a message to inbox #{inbox.id}: 131051 Type unknown to [FILTERED]")
    end

    it 'is one line when there is nothing to read: a kind Meta or the helpdesk does not know, a disappearing one, an empty one' do
      [
        [:unsupported, nil, { errors: errors }], [:unsupported, nil, { errors: [] }], [:ephemeral, {}, {}], [:poll, { name: 'Which one?' }, {}],
        [:interactive, { type: 'a_reply_of_tomorrow' }, {}], [:contacts, [], {}], [:order, {}, {}], [:location, nil, {}]
      ].each do |type, body, more|
        receive_message(type, body, **more)
        expect(message).to have_attributes(content: words('unavailable'), content_attributes: {}, message_type: 'incoming', source_id: 'w1')
        message.destroy!
        forget_whatsapp_locks
      end
    end

    it 'keeps the message it answers' do
      receive_message(:text, { body: 'First' })
      forget_whatsapp_locks
      sent = { from: WhatsappEventStubs::BUYER, id: 'w2', type: 'unsupported', context: { id: 'w1' } }
      described_class.new(inbox: channel.inbox, params: whatsapp_event(whatsapp_value(channel, messages: [sent]))).perform

      expect(inbox.messages.find_by!(source_id: 'w2').content_attributes['in_reply_to']).to eq(inbox.messages.find_by!(source_id: 'w1').id)
    end

    it 'does not make a message of a reaction or of the first opening of a chat' do
      receive_message(:reaction, { emoji: '+1', message_id: 'w0' })
      receive_message(:request_welcome)

      expect([inbox.messages.count, inbox.conversations.count]).to eq([0, 0])
    end
  end

  it 'writes out a catalogue order' do
    items = [{ product_retailer_id: 'MUG-1', quantity: '2', item_price: 10, currency: 'UAH' }, { product_retailer_id: 'SKU_7', quantity: 1 }]
    receive_message(:order, { catalog_id: 'c1', text: 'Gift wrap, please', product_items: items })

    expect(message.content).to eq("Order from the WhatsApp catalogue:\nMUG-1 × 2\nSKU_7 × 1\nNote: Gift wrap, please")
  end

  it 'takes the sender from the message when Meta lists no contacts' do
    receive_message(:text, { body: 'Hello' }, contacts: [])
    receive_message(:text, { body: 'By id' }, contacts: [], id: 'w2', from: nil, from_user_id: 'UA.2081978709342942')

    expect(inbox.messages.reorder(:id).map { |one| [one.content, one.sender.phone_number, one.conversation.contact_inbox.source_id] })
      .to eq([['Hello', "+#{WhatsappEventStubs::BUYER}", WhatsappEventStubs::BUYER], ['By id', nil, 'UA.2081978709342942']])
  end

  it 'still leaves out what a blocked contact writes' do
    contact = create(:contact, account: account, phone_number: "+#{WhatsappEventStubs::BUYER}", blocked: true)
    create(:contact_inbox, inbox: inbox, contact: contact, source_id: WhatsappEventStubs::BUYER)
    receive_message(:text, { body: 'Hello' })

    expect(inbox.messages).to be_empty
  end

  describe 'the lock of a message' do
    let(:key) { format(Redis::RedisKeys::MESSAGE_SOURCE_KEY, id: 'w1') }

    it 'is given back when the work fails, so the next run saves the message, once' do
      calls = 0
      allow(Conversation).to receive(:create!).and_wrap_original do |create, *args|
        (calls += 1) == 1 ? raise(ActiveRecord::StatementInvalid, 'gone') : create.call(*args)
      end

      expect { receive_message(:text, { body: 'Hello' }) }.to raise_error(ActiveRecord::StatementInvalid)
      expect(Redis::Alfred.exists?(key)).to be(false)
      2.times { receive_message(:text, { body: 'Hello' }) }

      expect(message.content).to eq('Hello')
      expect(Redis::Alfred.exists?(key)).to be(true)
    end

    it 'is given back when the process is told to stop in the middle' do
      allow(Conversation).to receive(:create!).and_raise(Interrupt)

      expect { receive_message(:text, { body: 'Hello' }) }.to raise_error(Interrupt)
      expect(Redis::Alfred.exists?(key)).to be(false)
    end

    it 'stays when another run holds it' do
      Redis::Alfred.set(key, true)
      receive_message(:text, { body: 'Hello' })

      expect([inbox.messages.count, Redis::Alfred.exists?(key)]).to eq([0, true])
    end

    it 'stays with the run that holds it when this one fails before it could take it' do
      Redis::Alfred.set(key, true)
      allow(channel.inbox).to receive(:messages).and_raise(ActiveRecord::StatementInvalid, 'gone')

      expect { receive_message(:text, { body: 'Hello' }) }.to raise_error(ActiveRecord::StatementInvalid)
      expect(Redis::Alfred.exists?(key)).to be(true)
    end

    it 'makes no second message when only the work after the save failed' do
      failed = false
      allow(MessageTemplates::HookExecutionService).to receive(:new).and_wrap_original do |make, **args|
        next make.call(**args) if failed

        failed = true
        raise Redis::CannotConnectError
      end

      expect { receive_message(:text, { body: 'Hello' }) }.to raise_error(Redis::CannotConnectError)
      receive_message(:text, { body: 'Hello' })

      expect(message.content).to eq('Hello')
    end
  end
end
