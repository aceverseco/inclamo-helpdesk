# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::TiktokShop::SendService do
  let(:account) { create(:account) }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
  let(:inbox) { connection.inbox }
  let(:conversation) do
    Inclamo::TiktokShop::Mapping.find_or_create_conversation!(
      connection, tiktok_conversation_id: '7400000000000000001',
                  buyer: { user_id: '7000000000000000001', im_user_id: '7100000000000000001', nickname: 'Test Buyer' }
    )
  end
  let(:bot) { create(:agent_bot, account: account) }
  let(:person) { create(:user, account: account, role: :agent) }
  let(:base) { 'https://open-api.tiktokglobalshop.com' }
  let(:send_address) { %r{\A#{base}/customer_service/202606/conversations/7400000000000000001/messages\?} }
  let(:thread_address) { %r{\A#{base}/customer_service/202309/conversations/7400000000000000001/messages\?} }
  let(:upload_address) { %r{\A#{base}/customer_service/202309/images/upload\?} }
  let(:json) { { 'Content-Type' => 'application/json' } }
  let(:keys) { Inclamo::TiktokShopMessageKey }

  around do |example|
    with_modified_env(TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs',
                      TIKTOK_SHOP_SERVICE_ID: '7000000000000000999', INCLAMO_E2E: nil) { example.run }
  end

  def ok(data)
    { status: 200, body: { code: 0, message: 'Success', request_id: 'req-ok', data: data }.to_json, headers: json }
  end

  def refusal(code, text)
    { status: 200, body: { code: code, message: text, request_id: 'req-refused' }.to_json, headers: json }
  end

  # TikTok's answers to Send Message in turn (then an accepted message each
  # time), and the bodies it was sent.
  def stub_sends(*answers)
    bodies = []
    stub_request(:post, send_address).to_return do |request|
      bodies << JSON.parse(request.body)
      answers.shift || ok('message_id' => "73000000000000#{format('%05d', bodies.size)}")
    end
    bodies
  end

  def reply(content, sender: bot, **attributes)
    message = build(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing,
                              content: content, **attributes)
    message.sender = sender
    yield message if block_given?
    message.save!
    message
  end

  def with_file(message, name, content_type, file_type: :image)
    attachment = message.attachments.new(account_id: account.id, file_type: file_type)
    attachment.file.attach(io: Rails.root.join('spec/assets', name).open, filename: name, content_type: content_type)
  end

  def perform(message)
    described_class.new(message: message).perform
    message.reload
  end

  # The dashboard's Retry: the message is not failed any more, and is sent again.
  def retry_reply(message)
    Messages::StatusUpdateService.new(message, 'sent').perform
    perform(message)
  end

  # The conversation as TikTok lists it (Get Conversation Messages), the
  # newest message first, a page per list; the requests it answered.
  def stub_thread(*pages)
    asked = []
    stub_request(:get, thread_address).to_return do |request|
      asked << URI.decode_www_form(request.uri.query).to_h
      number = asked.last['page_token'].to_i
      ok('messages' => pages[number] || [], 'next_page_token' => pages[number + 1] ? (number + 1).to_s : '')
    end
    asked
  end

  def listed(text, id: '7300000000000000501', role: 'ROBOT', at: Time.current)
    { 'id' => id, 'type' => 'TEXT', 'content' => { content: text }.to_json, 'create_time' => at.to_i, 'is_visible' => true,
      'sender' => { 'im_user_id' => '7100000000000000002', 'role' => role } }
  end

  def text_of(body)
    JSON.parse(body['content'])['content']
  end

  # The webhook notification of a text sent in the conversation.
  def echo_of(text, message_id:, role: 'ROBOT')
    { 'type' => 14, 'tts_notification_id' => '7320000000000000501', 'shop_id' => connection.shop_id, 'timestamp' => Time.current.to_i,
      'data' => { 'message_id' => message_id, 'conversation_id' => '7400000000000000001', 'type' => 'TEXT',
                  'content' => { content: text }.to_json, 'create_time' => Time.current.to_i,
                  'is_visible' => true, 'sender' => { 'im_user_id' => '7100000000000000002', 'role' => role } } }
  end

  describe 'a text reply' do
    it "leaves as plain text with the AI agent's ROBOT role, its TikTok id kept on the key and as the source id" do
      bodies = stub_sends(ok('message_id' => '7300000000000000101'))
      message = reply("**Good news!** Your parcel left today. Track it at https://track.example.com/abc or write to help@example.com.\n")

      perform(message)

      expect(bodies.sole).to eq('type' => 'TEXT', 'content' => { content: 'Good news! Your parcel left today. Track it at or write to.' }.to_json,
                                'sender_role' => 'ROBOT')
      expect(message.source_id).to eq('7300000000000000101')
      expect(message.status).to eq('sent')
      key = keys.sole
      expect(key.attributes.slice('kind', 'message_id', 'shop_id', 'tiktok_conversation_id', 'chatwoot_message_id', 'nonce'))
        .to eq('kind' => 'sent', 'message_id' => '7300000000000000101', 'shop_id' => connection.shop_id,
               'tiktok_conversation_id' => '7400000000000000001', 'chatwoot_message_id' => message.id, 'nonce' => nil)
    end

    it "leaves with the CUSTOMER_SERVICE role when a person wrote it" do
      bodies = stub_sends

      perform(reply('Hello, I am taking over from here.', sender: person))

      expect(bodies.sole['sender_role']).to eq('CUSTOMER_SERVICE')
    end

    it 'leaves with the SYSTEM role when no one wrote it (an automation)' do
      bodies = stub_sends

      perform(reply('Thanks for your message. We answer within a day.', sender: nil))

      expect(bodies.sole['sender_role']).to eq('SYSTEM')
    end

    it 'makes two messages of a reply of 3,000 characters, split at a sentence boundary' do
      bodies = stub_sends
      sentence = 'Your order is packed and waits for the courier at our warehouse today. '
      long = (sentence * 43).strip
      expect(long.length).to be_between(2_990, 3_100)

      message = perform(reply(long))

      texts = bodies.map { |body| text_of(body) }
      expect(texts.size).to eq(2)
      expect(texts).to all(satisfy { |text| text.length <= 2_000 })
      expect(texts.first).to end_with('today.')
      expect(texts.join(' ')).to eq(long)
      expect(keys.where(chatwoot_message_id: message.id, kind: 'sent').count).to eq(2)
      expect(message.source_id).to eq('7300000000000000002')
    end

    it 'marks a reply that is only a link failed with a clear reason, and sends nothing' do
      stub_sends

      message = perform(reply('https://shop.example.com/products/blue-lamp', sender: person))

      expect(a_request(:post, send_address)).not_to have_been_made
      expect(message.status).to eq('failed')
      expect(message.external_error).to include('TikTok Shop does not allow links')
      expect(conversation.messages.where(private: true)).to be_empty
      expect(keys.count).to eq(0)
    end
  end

  describe 'what a person wrote and the buyer did not get' do
    def notes
      conversation.messages.where(private: true).order(:id)
    end

    it 'is told to the team in one private note under the reply, by its kind and never by itself' do
      bodies = stub_sends
      logged = []
      allow(Rails.logger).to receive(:warn) { |line| logged << line }
      message = perform(reply('Call 050 123 45 67, write to help@example.com or see https://example.com/a.', sender: person))

      expect(text_of(bodies.sole)).to eq('Call, write to or see.')
      expect(notes.sole).to have_attributes(sender: nil, message_type: 'outgoing', in_reply_to: message.id)
      expect(notes.sole.content).to eq('TikTok Shop does not allow links or contact details in messages. ' \
                                       'Removed from this reply before the buyer received it: links, email addresses, phone numbers.')
      expect(message).to have_attributes(status: 'sent', content: include('050 123 45 67'))
      expect(logged).to be_empty

      SendReplyJob.perform_now(notes.sole.id)
      expect(bodies.size).to eq(1)
    end

    it "is told in the account's language" do
      account.update!(locale: 'uk')
      stub_sends

      perform(reply('Ми є і тут: @example_store', sender: person))

      expect(notes.sole.content).to eq('TikTok Shop не дозволяє посилань і контактних даних у повідомленнях. ' \
                                       'Перш ніж покупець отримав цю відповідь, з неї вилучено: імена акаунтів.')
    end

    it 'is told once, when the first of it has left, however often the reply is retried' do
      long = "#{('Your order is packed and waits for the courier at our warehouse today. ' * 43).strip} See example.com."
      stub_sends(ok('message_id' => '7300000000000000201'), refusal(45_101_006, 'You cannot send the message containing sensitive content.'))

      message = perform(reply(long, sender: person))
      expect(message.status).to eq('failed')
      expect(notes.count).to eq(1)

      retry_reply(message)
      expect(message.status).to eq('sent')
      expect(notes.count).to eq(1)
    end

    it 'is told once when two attempts at the reply end at the same time' do
      stub_sends
      message = reply('See https://example.com/a for it.', sender: person)
      # The other attempt read the message before the first one had told the team.
      other = described_class.new(message: Message.find(message.id))
      perform(message)
      other.send(:note_what_was_removed)

      expect(notes.count).to eq(1)
    end

    it 'is not told when nothing was removed, nothing left, or no person wrote the reply' do
      stub_sends(refusal(45_101_006, 'You cannot send the message containing sensitive content.'))

      expect(perform(reply('See https://example.com/a for it.', sender: person)).status).to eq('failed')
      perform(reply('**It costs** 12 299 000, order 576000000000000001.', sender: person))
      perform(reply('See https://example.com/a for it.'))
      perform(reply('See https://example.com/a for it.', sender: nil))

      expect(notes).to be_empty
    end

    it 'never fails the reply that has left' do
      stub_sends
      allow(Messages::MessageBuilder).to receive(:new).and_raise(ActiveRecord::StatementInvalid)

      expect(perform(reply('See https://example.com/a for it.', sender: person))).to have_attributes(status: 'sent', source_id: be_present)
    end
  end

  describe "marking the buyer's messages as read" do
    let(:read_address) { %r{\A#{base}/customer_service/202309/conversations/7400000000000000001/messages/read\?} }
    let(:long) { ('Your order is packed and waits for the courier at our warehouse today. ' * 43).strip }
    # The calls TikTok got, in their order.
    let(:calls) { [] }

    before do
      stub_request(:post, send_address).to_return do
        calls << :send
        ok('message_id' => "73000000000000#{format('%05d', calls.size)}")
      end
      stub_read
    end

    def stub_read(answer = ok({}))
      stub_request(:post, read_address).to_return do
        calls << :read
        answer
      end
    end

    def buyer_writes(content = 'Where is my parcel?')
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: content,
                       sender: conversation.contact)
    end

    it "marks them right before a person's reply" do
      buyer_writes

      expect(perform(reply('It is on its way.', sender: person)).status).to eq('sent')

      expect(calls).to eq(%i[read send])
    end

    it "marks them right before the AI agent's reply" do
      buyer_writes

      expect(perform(reply('It is on its way.')).status).to eq('sent')

      expect(calls).to eq(%i[read send])
    end

    it 'marks them once for a reply that leaves as several messages' do
      buyer_writes

      perform(reply(long))

      expect(calls).to eq(%i[read send send])
    end

    it "marks them before the AI agent's card, and not again for its text after the card" do
      buyer_writes
      card = Inclamo::TiktokShop::Mapping.checked_card_attributes('product', '1729000000000000001', conversation)

      perform(reply('Blue lamp', content_attributes: card))
      perform(reply('It is in stock.'))

      expect(calls).to eq(%i[read send send])
    end

    # The first attempt reached the buyer, but TikTok's answer never came. Its
    # echo may arrive while a Retry waits for the read call's answer.
    it 'takes the echo of the earlier attempt that arrives meanwhile, and does not send the reply again' do
      buyer_writes
      stub_request(:post, send_address).to_timeout
      message = perform(reply('It is on its way.', sender: person))
      expect(message.status).to eq('failed')
      conversation.update!(status: :pending)
      sends = stub_sends
      taken = nil
      stub_request(:post, read_address).to_return do
        taken = Inclamo::TiktokShop::Inbound.notification(echo_of('It is on its way.', message_id: '7300000000000000501', role: 'CUSTOMER_SERVICE'))
        ok({})
      end

      Messages::StatusUpdateService.new(message, 'sent').perform
      perform(message)

      expect(taken).to eq(:known)
      expect(sends).to be_empty
      expect(message).to have_attributes(status: 'sent', source_id: '7300000000000000501')
      expect(conversation.messages.outgoing.sole).to eq(message)
      expect(conversation.reload).to be_pending
    end

    it 'does not mark them for a text no one wrote, but for the reply after it' do
      buyer_writes

      perform(reply('Thanks for your message. We answer within a day.', sender: nil))
      expect(calls).to eq(%i[send])

      perform(reply('It is on its way.'))
      expect(calls).to eq(%i[send read send])
    end

    it 'asks nothing when the buyer wrote nothing since the last reply, or nothing at all' do
      perform(reply('Hello from the shop.', sender: person))
      expect(calls).to eq(%i[send])

      buyer_writes
      perform(reply('It is on its way.'))
      perform(reply('It arrives tomorrow.', sender: person))
      expect(calls).to eq(%i[send read send send])

      buyer_writes('Thank you!')
      perform(reply('You are welcome.'))
      expect(calls).to eq(%i[send read send send read send])
    end

    it 'does not mark them for a reply that cannot leave' do
      buyer_writes

      expect(perform(reply('https://shop.example.com/products/blue-lamp')).status).to eq('failed')

      expect(calls).to be_empty
    end

    it 'gives TikTok less time for it than for the reply' do
      buyer_writes
      limits = {}
      allow(Inclamo::TiktokShop::Http).to receive(:request).and_wrap_original do |original, method, uri, **options|
        limits[uri.path.split('/').last] = options[:time_limit]
        original.call(method, uri, **options)
      end

      perform(reply('It is on its way.'))

      expect(limits).to eq('read' => 2, 'messages' => 10)
    end

    describe 'when it fails' do
      let(:warnings) { [] }

      before do
        buyer_writes('My parcel never came, I am Jane Example.')
        allow(Rails.logger).to receive(:warn).and_wrap_original do |original, *args, &block|
          warnings << (args.first || block&.call).to_s
          original.call(*args, &block)
        end
      end

      def expect_reply_sent_with_warning(ending)
        message = perform(reply('It is on its way.', sender: person))

        expect(calls.last).to eq(:send)
        expect(message).to have_attributes(status: 'sent', external_error: nil)
        expect(message.source_id).to be_present
        expect(warnings.grep(/marked as read/))
          .to eq(["[inclamo] TikTok Shop reply #{message.id} goes out without the buyer's messages marked as read: #{ending}"])
        expect(connection.reload).to be_connected
        expect(connection.access_token).to be_present
      end

      it 'sends the reply when the daily quota is used up' do
        stub_read(refusal(45_101_004, 'The query quota has been reached (10000 request per day).'))

        expect_reply_sent_with_warning('Inclamo::TiktokShop::Error::QuotaExceeded (45101004)')
      end

      it 'sends the reply when TikTok does not know the conversation' do
        stub_read(refusal(45_101_003, 'Record not found. Please check the parameters.'))

        expect_reply_sent_with_warning('Inclamo::TiktokShop::Error::NotFound (45101003)')
      end

      it 'sends the reply, and keeps the shop connected, when TikTok refuses the token' do
        stub_read(status: 401, body: { code: 105_002, message: 'Expired credentials' }.to_json, headers: json)

        expect_reply_sent_with_warning('Inclamo::TiktokShop::Error::Unauthorized (105002)')
      end

      it 'sends the reply when TikTok does not answer in time' do
        stub_request(:post, read_address).to_raise(Net::ReadTimeout)

        expect_reply_sent_with_warning('Inclamo::TiktokShop::Error::Timeout')
      end

      it 'sends the reply when anything else goes wrong' do
        allow_any_instance_of(Inclamo::TiktokShop::Client).to receive(:mark_messages_read).and_raise(KeyError, 'Jane Example') # rubocop:disable RSpec/AnyInstance

        expect_reply_sent_with_warning('KeyError')
      end
    end
  end

  describe 'images and cards' do
    it 'uploads an image and sends it as IMAGE after the text' do
      uploads = []
      stub_request(:post, upload_address).to_return do |request|
        uploads << request
        ok('url' => 'https://p16-oec.example.com/image-for-specs.png', 'width' => 64, 'height' => 64)
      end
      bodies = stub_sends

      message = perform(reply('Here is the photo.', sender: person) { |draft| with_file(draft, 'avatar.png', 'image/png') })

      expect(uploads.sole.headers['Content-Type']).to start_with('multipart/form-data; boundary=')
      expect(uploads.sole.body).to include('name="data"; filename="avatar.png"')
      expect(bodies.map { |body| body['type'] }).to eq(%w[TEXT IMAGE])
      expect(JSON.parse(bodies.last['content'])).to eq('url' => 'https://p16-oec.example.com/image-for-specs.png', 'width' => 64, 'height' => 64)
      expect(message.status).to eq('sent')
    end

    it 'marks an attachment TikTok Shop cannot take failed, and sends nothing of the reply' do
      stub_sends

      message = perform(reply('Our terms are attached.', sender: person) { |draft| with_file(draft, 'sample.pdf', 'application/pdf', file_type: :file) })

      expect(a_request(:post, send_address)).not_to have_been_made
      expect(message.status).to eq('failed')
      expect(message.external_error).to include('only images')
    end

    it 'sends a product card by its id as PRODUCT_CARD, without its label' do
      bodies = stub_sends
      card = Inclamo::TiktokShop::Mapping.checked_card_attributes('product', '1729000000000000001', conversation)

      perform(reply('Blue lamp', content_attributes: card))

      expect(bodies.sole).to eq('type' => 'PRODUCT_CARD', 'content' => { product_id: '1729000000000000001' }.to_json, 'sender_role' => 'ROBOT')
    end

    it 'sends an order card by its id as ORDER_CARD' do
      bodies = stub_sends
      card = Inclamo::TiktokShop::Mapping.checked_card_attributes('order', '5770000000000000001', conversation)

      perform(reply('Order 5770000000000000001', sender: person, content_attributes: card))

      expect(bodies.sole).to eq('type' => 'ORDER_CARD', 'content' => { order_id: '5770000000000000001' }.to_json,
                                'sender_role' => 'CUSTOMER_SERVICE')
    end

    # Chatwoot's own message API takes any content_attributes, from a member
    # or from a bot's token: a card set there was never checked for the buyer.
    it 'sends no card that was not checked for this conversation, and says why' do
      stub_sends
      unchecked = Inclamo::TiktokShop::Mapping.card_attributes('order', '5760000000000000099')
      other_conversation = create(:conversation, account: account, inbox: inbox)
      elsewhere = Inclamo::TiktokShop::Mapping.checked_card_attributes('order', '5760000000000000099', other_conversation)
      edited = Inclamo::TiktokShop::Mapping.checked_card_attributes('order', '5760000000000000001', conversation)
      edited['inclamo_tiktok_card']['id'] = '5760000000000000099'

      sent = [unchecked, elsewhere, edited].map { |card| perform(reply('Order 5760000000000000099', sender: person, content_attributes: card)) }

      expect(a_request(:post, send_address)).not_to have_been_made
      expect(sent.map(&:status)).to all(eq('failed'))
      expect(sent.map(&:external_error)).to all(include('not checked against TikTok Shop'))
      expect(keys.count).to eq(0)
    end
  end

  describe 'a refusal' do
    it "marks the message failed with TikTok's reason, and leaves nothing in flight" do
      stub_sends(refusal(45_101_006, 'You cannot send the message containing sensitive content. Please check the message.'))

      message = perform(reply('Plain words.'))

      expect(message.status).to eq('failed')
      expect(message.external_error).to include('TikTok Shop refused the reply').and include('45101006').and include('sensitive content')
      expect(message.source_id).to be_nil
      expect(keys.count).to eq(0)
    end

    it 'stops at the first refused part, and a second attempt sends only the parts that had not left' do
      bodies = stub_sends(ok('message_id' => '7300000000000000201'), refusal(45_101_006, 'You cannot send the message containing sensitive content.'))
      long = ('Your order is packed and waits for the courier at our warehouse today. ' * 43).strip
      message = perform(reply(long))

      expect(message.status).to eq('failed')
      expect(message.external_error).to include('1 of 2 messages of this reply were sent')
      expect(keys.where(chatwoot_message_id: message.id).pluck(:kind)).to eq(['sent'])
      first = text_of(bodies.first)

      Messages::StatusUpdateService.new(message, 'sent').perform
      perform(message)

      expect(bodies.size).to eq(3)
      expect(text_of(bodies.last)).not_to eq(first)
      expect(bodies.map { |body| text_of(body) }.count(first)).to eq(1)
      expect(message.status).to eq('sent')
      expect(message.source_id).to eq('7300000000000000003')
      expect(keys.where(chatwoot_message_id: message.id, kind: 'sent').pluck(:message_id))
        .to contain_exactly('7300000000000000201', '7300000000000000003')
    end

    it 'sends nothing more when TikTok says the conversation cannot receive messages' do
      bodies = stub_sends(refusal(45_109_001, 'Unable to send messages due to conversation rules.'))
      long = ('Your order is packed and waits for the courier at our warehouse today. ' * 43).strip

      message = perform(reply(long, sender: person))

      expect(bodies.size).to eq(1)
      expect(message.status).to eq('failed')
      expect(message.external_error).to include('does not allow messages in this conversation now').and include('45109001')
      expect(keys.count).to eq(0)
    end

    it 'takes the late echo of a send TikTok never answered for ours, and Retry does not send it again' do
      stub_request(:post, send_address).to_timeout
      message = perform(reply('Your parcel is on its way.'))
      expect(message.status).to eq('failed')
      echo = echo_of('Your parcel is on its way.', message_id: '7300000000000000501')

      travel(Inclamo::TiktokShop::Inbound::Receive::IN_FLIGHT + 1.minute) do
        expect(Inclamo::TiktokShop::Inbound.notification(echo)).to eq(:known)
      end

      expect(conversation.messages.where(content: 'Your parcel is on its way.').count).to eq(1)
      WebMock.reset!
      stub_sends
      Messages::StatusUpdateService.new(message, 'sent').perform
      perform(message)

      expect(a_request(:post, send_address)).not_to have_been_made
      expect(message).to have_attributes(status: 'sent', source_id: '7300000000000000501')
    end

    describe 'when TikTok never confirmed the send, on Retry' do
      let(:in_flight) { Inclamo::TiktokShop::Inbound::Receive::IN_FLIGHT }
      let(:message) { perform(reply('Your parcel is on its way.')) }
      let!(:unconfirmed) do
        stub_request(:post, send_address).to_timeout
        message
        keys.sole
      end
      let!(:sends) { stub_sends }

      it 'says that the reply may have arrived, and keeps the send in flight' do
        expect(message.status).to eq('failed')
        expect(message.external_error).to include('may have reached the buyer')
        expect(unconfirmed.kind).to eq('pending')
      end

      it 'finds it on TikTok before its echo has come, and does not send it again' do
        asked = stub_thread([listed('Hello', id: '7300000000000000502', role: 'BUYER'), listed('Your parcel is on its way.')])

        retry_reply(message)

        expect(sends).to be_empty
        expect(message).to have_attributes(status: 'sent', source_id: '7300000000000000501', external_error: nil)
        expect(keys.sole).to have_attributes(kind: 'sent', message_id: '7300000000000000501')
        expect(asked.sole).to include('sort_order' => 'DESC', 'sort_field' => 'create_time', 'page_size' => '10')
        expect(Inclamo::TiktokShop::Inbound.notification(echo_of('Your parcel is on its way.', message_id: '7300000000000000501'))).to eq(:known)
      end

      it 'sends it again once TikTok shows that it did not arrive' do
        same_words_before = listed('Your parcel is on its way.', at: 1.hour.ago)
        keys.claim_received(shop_id: connection.shop_id, message_id: '7300000000000000503')
        stub_thread([listed('Your parcel is on its way.', id: '7300000000000000503'),
                     listed('Your parcel is on its way.', id: '7300000000000000504', role: 'BUYER'),
                     same_words_before])

        travel(in_flight + 1.second) { retry_reply(message) }

        expect(sends.size).to eq(1)
        expect(message).to have_attributes(status: 'sent', source_id: '7300000000000000001')
        expect(keys.where(chatwoot_message_id: message.id).pluck(:kind)).to eq(['sent'])
      end

      it 'sends nothing while the send may still be in flight, and says that its outcome is unknown' do
        stub_thread([])

        retry_reply(message)

        expect(sends).to be_empty
        expect(message.status).to eq('failed')
        expect(message.external_error).to start_with('It is not known whether an earlier attempt at this reply reached the buyer')
        expect(unconfirmed.reload.kind).to eq('pending')
      end

      it 'sends nothing when TikTok does not answer for the conversation' do
        stub_request(:get, thread_address).to_timeout

        travel(in_flight + 1.second) { retry_reply(message) }

        expect(sends).to be_empty
        expect(message.external_error).to include('nothing was sent again')
        expect(unconfirmed.reload.kind).to eq('pending')
      end

      it 'sends nothing when the conversation is too long to be read back to the send' do
        later = Array.new(Inclamo::TiktokShop::EarlierSends::PAGES + 1) do |page|
          [listed('Another reply.', id: "73000000000000006#{format('%02d', page)}")]
        end
        asked = stub_thread(*later)

        travel(in_flight + 1.second) { retry_reply(message) }

        expect(asked.size).to eq(Inclamo::TiktokShop::EarlierSends::PAGES)
        expect(sends).to be_empty
        expect(message.external_error).to include('nothing was sent again')
        expect(unconfirmed.reload.kind).to eq('pending')
      end

      it "says it in the account's language" do
        account.update!(locale: 'uk')
        stub_thread([])

        retry_reply(message)

        expect(message.external_error).to start_with('Невідомо, чи дійшла до покупця попередня спроба надіслати цю відповідь')
      end
    end

    it 'looks only for the part TikTok never confirmed, and sends the rest' do
      first_part = nil
      stub_request(:post, send_address).to_return do |request|
        first_part = text_of(JSON.parse(request.body))
        ok('message_id' => '7300000000000000201')
      end.then.to_timeout
      message = perform(reply(('Your order is packed and waits for the courier at our warehouse today. ' * 43).strip))
      expect(message.external_error).to include('may have reached the buyer').and include('1 of 2 messages')
      stub_thread([])
      sends = stub_sends

      travel(Inclamo::TiktokShop::Inbound::Receive::IN_FLIGHT + 1.second) { retry_reply(message) }

      expect(sends.size).to eq(1)
      expect(text_of(sends.sole)).not_to eq(first_part)
      expect(message.status).to eq('sent')
    end

    it 'sends nothing for a shop that is no longer connected' do
      stub_sends
      message = reply('Plain words.')
      connection.revoke!(hand_over: false)

      perform(message)

      expect(a_request(:post, send_address)).not_to have_been_made
      expect(message.reload.status).to eq('failed')
      expect(message.external_error).to include('not connected')
    end
  end

  describe 'what is never sent' do
    it 'sends no private note and no incoming message' do
      stub_sends

      perform(reply('A note for the team only.', private: true))
      perform(create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: 'Hi'))

      expect(a_request(:post, send_address)).not_to have_been_made
    end

    it 'sends no message the helpdesk took in from TikTok' do
      stub_sends
      from_seller_center = reply('Answered in Seller Center.', sender: nil)
      keys.create!(shop_id: connection.shop_id, message_id: '7300000000000000301', kind: 'received', chatwoot_message_id: from_seller_center.id)
      with_source = reply('Answered in Seller Center too.', sender: nil, source_id: '7300000000000000302')

      perform(from_seller_center)
      perform(with_source)

      expect(a_request(:post, send_address)).not_to have_been_made
    end
  end

  it 'takes as its own the echo of a send that the webhook claimed before TikTok answered' do
    stub_request(:post, send_address).to_return do
      keys.claim_received(shop_id: connection.shop_id, message_id: '7300000000000000401', tiktok_conversation_id: '7400000000000000001')
      ok('message_id' => '7300000000000000401')
    end
    message = reply('Plain words.')

    perform(message)

    expect(message.status).to eq('sent')
    expect(message.source_id).to eq('7300000000000000401')
    expect(keys.sole.attributes.slice('kind', 'message_id', 'chatwoot_message_id'))
      .to eq('kind' => 'sent', 'message_id' => '7300000000000000401', 'chatwoot_message_id' => message.id)
  end
end
