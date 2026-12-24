# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

# TikTok Shop's notifications into the shop's inbox (docs/tiktok-shop-channel.md,
# docs/behavior/tiktok-shop-channel/spec.md, "A buyer's message is received
# once and echoes are never taken as the buyer's"). TikTok's open API is
# stubbed; every id and name is made up.
RSpec.describe Inclamo::TiktokShop::Inbound do
  include AiServiceStubs

  let(:app_env) do
    { TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs', TIKTOK_SHOP_SERVICE_ID: '7000000000000000999' }
  end
  let(:api) { 'https://open-api.tiktokglobalshop.com' }
  let(:account) { create(:account) }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
  let(:inbox) { connection.inbox }
  let(:thread_id) { '7400000000000000001' }
  let(:buyer) do
    { 'im_user_id' => '7100000000000000001', 'role' => 'BUYER', 'nickname' => 'Test Buyer',
      'avatar' => 'https://avatars.example.com/test-buyer.png', 'user_id' => '7000000000000000001' }
  end
  let(:shop) { { 'im_user_id' => '7100000000000000002', 'role' => 'SHOP', 'nickname' => 'Example TikTok Shop', 'user_id' => '7000000000000000002' } }

  around { |example| with_modified_env(app_env) { example.run } }

  def ok(data)
    { status: 200, body: { code: 0, message: 'Success', request_id: 'req-1', data: data }.to_json, headers: { 'Content-Type' => 'application/json' } }
  end

  def refused(code)
    { status: 200, body: { code: code, message: 'Refused for specs', request_id: 'req-2' }.to_json,
      headers: { 'Content-Type' => 'application/json' } }
  end

  def stub_conversation(participants = [buyer, shop])
    stub_request(:get, %r{\A#{api}/customer_service/202601/conversations/#{thread_id}\?})
      .to_return(ok('conversation' => { 'id' => thread_id, 'participant_count' => 2, 'participants' => participants }))
  end

  def message(id, role: 'BUYER', type: 'TEXT', content: { content: 'Where is my parcel?' }, visible: true, at: Time.current.to_i)
    { 'message_id' => id, 'index' => id, 'conversation_id' => thread_id, 'type' => type, 'content' => content.to_json,
      'create_time' => at, 'is_visible' => visible, 'sender' => { 'im_user_id' => '7100000000000000001', 'role' => role } }
  end

  def notification(id, notification_id: "7320000#{id}", **)
    { 'type' => 14, 'tts_notification_id' => notification_id, 'shop_id' => connection.shop_id, 'timestamp' => Time.current.to_i,
      'data' => message(id, **) }
  end

  def take_in(id, **)
    described_class.notification(notification(id, **))
  end

  def tiktok_conversation
    Inclamo::TiktokShop::Mapping.conversation_for(connection, thread_id)
  end

  describe "a buyer's message" do
    it 'opens a Pending conversation of the shop for the AI agent, with the buyer TikTok names and nothing else' do
      connect_ai_agent(account, [inbox])
      lookup = stub_conversation

      expect(take_in('7300000000000000101')).to eq(:created)

      conversation = tiktok_conversation
      expect(conversation).to have_attributes(inbox_id: inbox.id, status: 'pending')
      expect(conversation.custom_attributes).to include('inclamo_channel' => 'tiktok_shop')
      expect(conversation.additional_attributes).to include('tiktok_conversation_id' => thread_id, 'tiktok_shop_id' => connection.shop_id,
                                                            'tiktok_buyer_user_id' => '7000000000000000001')
      expect(conversation.contact).to have_attributes(name: 'Test Buyer', email: nil, phone_number: nil)
      expect(conversation.contact_inbox.source_id).to eq('7000000000000000001')
      expect(conversation.messages.sole).to have_attributes(message_type: 'incoming', content: 'Where is my parcel?',
                                                            source_id: '7300000000000000101', sender: conversation.contact)
      expect(Avatar::AvatarFromUrlJob).to have_been_enqueued
      expect(lookup).to have_been_requested.once
    end

    it 'opens the conversation for the team where the AI agent does not serve the inbox' do
      stub_conversation

      take_in('7300000000000000101')

      expect(tiktok_conversation.status).to eq('open')
    end

    it 'is taken once, however often TikTok delivers it, and the next one joins the same conversation' do
      lookup = stub_conversation

      results = [take_in('7300000000000000101', notification_id: '7320000000000000001'),
                 take_in('7300000000000000101', notification_id: '7320000000000000002'),
                 take_in('7300000000000000101', notification_id: '7320000000000000002'),
                 take_in('7300000000000000102', content: { content: 'Any news?' })]

      expect(results).to eq(%i[created known known created])
      expect(tiktok_conversation.messages.pluck(:content)).to eq(['Where is my parcel?', 'Any news?'])
      expect(Conversation.where(inbox_id: inbox.id).count).to eq(1)
      expect(lookup).to have_been_requested.once
    end

    it 'reopens the conversation the team resolved' do
      connect_ai_agent(account, [inbox])
      stub_conversation
      take_in('7300000000000000101')
      tiktok_conversation.update!(status: :resolved)

      take_in('7300000000000000102', content: { content: 'One more question' })

      expect(tiktok_conversation.reload.status).to eq('pending')
      expect(Conversation.where(inbox_id: inbox.id).count).to eq(1)
    end

    it 'is never held back by a send of ours in flight' do
      stub_conversation
      take_in('7300000000000000101')
      Inclamo::TiktokShopMessageKey.begin_send!(shop_id: connection.shop_id, tiktok_conversation_id: thread_id, chatwoot_message_id: 1)

      expect(take_in('7300000000000000102', content: { content: 'Hello?' })).to eq(:created)
    end
  end

  describe 'our own replies coming back' do
    before do
      stub_conversation
      take_in('7300000000000000101')
    end

    it 'drops the echo of a reply TikTok has answered' do
      key = Inclamo::TiktokShopMessageKey.begin_send!(shop_id: connection.shop_id, tiktok_conversation_id: thread_id, chatwoot_message_id: 1)
      key.mark_sent!('7300000000000000201')

      expect(take_in('7300000000000000201', role: 'ROBOT', content: { content: 'Your parcel is on its way.' })).to eq(:known)
      expect(take_in('7300000000000000201', role: 'CUSTOMER_SERVICE', notification_id: '7320000000000000009')).to eq(:known)
      expect(tiktok_conversation.messages.count).to eq(1)
    end

    it 'waits for a send still in flight, then drops its echo once the send has returned' do
      key = Inclamo::TiktokShopMessageKey.begin_send!(shop_id: connection.shop_id, tiktok_conversation_id: thread_id, chatwoot_message_id: 1)

      expect(take_in('7300000000000000201', role: 'ROBOT')).to eq(:in_flight)
      # A greeting or an automation's reply leaves with the SYSTEM role.
      expect(take_in('7300000000000000201', role: 'SYSTEM', type: 'NOTIFICATION')).to eq(:in_flight)
      expect(Inclamo::TiktokShopMessageKey.known?(shop_id: connection.shop_id, message_id: '7300000000000000201')).to be(false)

      key.mark_sent!('7300000000000000201')

      expect(take_in('7300000000000000201', role: 'ROBOT')).to eq(:known)
      expect(tiktok_conversation.messages.incoming.count).to eq(1)
      expect(tiktok_conversation.messages.count).to eq(1)
    end

    it 'shows a robot message once no send of ours is in flight any more' do
      Inclamo::TiktokShopMessageKey.begin_send!(shop_id: connection.shop_id, tiktok_conversation_id: thread_id, chatwoot_message_id: 1)

      travel(Inclamo::TiktokShop::Inbound::Receive::IN_FLIGHT + 1.second) do
        expect(take_in('7300000000000000201', role: 'ROBOT', content: { content: 'Thanks for waiting.' })).to eq(:created)
      end
      expect(tiktok_conversation.messages.last).to have_attributes(message_type: 'outgoing', content: 'Thanks for waiting.')
    end
  end

  describe 'the shop speaking in TikTok' do
    before do
      connect_ai_agent(account, [inbox])
      stub_conversation
      take_in('7300000000000000101')
      allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original
    end

    it "shows a person's reply from Seller Center as the shop's and hands the conversation to the team" do
      expect(take_in('7300000000000000301', role: 'CUSTOMER_SERVICE', content: { content: 'Hi, this is Sam from the shop.' })).to eq(:created)

      reply = tiktok_conversation.messages.find_by!(source_id: '7300000000000000301')
      expect(reply).to have_attributes(message_type: 'outgoing', content: 'Hi, this is Sam from the shop.', sender: nil, status: 'delivered',
                                       source_id: '7300000000000000301')
      expect(reply.content_attributes).to include('external_echo' => true)
      expect(tiktok_conversation.reload).to have_attributes(status: 'open', assignee_agent_bot_id: nil)
      expect(Rails.configuration.dispatcher).to have_received(:dispatch)
        .with(Events::Types::CONVERSATION_BOT_HANDOFF, anything, hash_including(conversation: tiktok_conversation))
    end

    it "shows the shop's auto-reply, TikTok's robot and a system line without a hand-over" do
      take_in('7300000000000000302', role: 'SHOP', content: { content: 'Thanks for your message!' })
      take_in('7300000000000000303', role: 'ROBOT', content: { content: 'Our team replies within a day.' })
      take_in('7300000000000000304', role: 'SYSTEM', type: 'NOTIFICATION', content: { content: 'The buyer is viewing an order.' })

      shown = tiktok_conversation.messages.where(source_id: %w[7300000000000000302 7300000000000000303 7300000000000000304]).order(:id)
      expect(shown.map { |one| [one.message_type, one.content, one.sender_id] }).to eq(
        [['outgoing', 'Thanks for your message!', nil], ['outgoing', 'Our team replies within a day.', nil],
         ['activity', 'The buyer is viewing an order.', nil]]
      )
      expect(shown.map { |one| one.content_attributes['external_echo'] }).to all(be_nil)
      expect(tiktok_conversation.reload.status).to eq('pending')
      expect(Rails.configuration.dispatcher).not_to have_received(:dispatch).with(Events::Types::CONVERSATION_BOT_HANDOFF, anything, anything)
    end

    it 'keeps what the shop wrote as it was sent, placeholders included' do
      take_in('7300000000000000305', role: 'CUSTOMER_SERVICE', content: { content: 'Your name: {{contact.name}}' })

      expect(tiktok_conversation.messages.find_by!(source_id: '7300000000000000305').content).to eq('Your name: {{contact.name}}')
    end
  end

  it 'does not show a message TikTok marks invisible, and takes it once' do
    stub_conversation
    take_in('7300000000000000101')

    expect(take_in('7300000000000000401', role: 'SYSTEM', visible: false, content: { content: 'Rate this conversation' })).to eq(:hidden)
    expect(take_in('7300000000000000401', role: 'SYSTEM', visible: false, notification_id: '7320000000000000099')).to eq(:known)
    expect(tiktok_conversation.messages.count).to eq(1)
  end

  it "opens no conversation with an auto-reply that comes before the buyer's first message" do
    lookup = stub_conversation

    expect(take_in('7300000000000000501', role: 'SHOP', content: { content: 'Welcome!' })).to eq(:not_opening)
    expect(Conversation.where(inbox_id: inbox.id)).to be_empty
    expect(lookup).not_to have_been_requested
  end

  describe 'pictures and cards' do
    let(:picture) { 'https://images.example.com/buyer-photo-1' }

    before do
      stub_conversation
      allow(Resolv).to receive(:getaddresses).and_call_original
      allow(Resolv).to receive(:getaddresses).with('images.example.com').and_return(['93.184.216.34'])
    end

    it "keeps a buyer's image as an attachment" do
      stub_request(:get, picture).to_return(status: 200, body: File.binread(Rails.root.join('spec/assets/avatar.png')),
                                            headers: { 'Content-Type' => 'image/png' })

      take_in('7300000000000000601', type: 'IMAGE', content: { url: picture, width: '304', height: '290' })

      shown = tiktok_conversation.messages.sole
      expect(shown).to have_attributes(message_type: 'incoming', content: nil)
      expect(shown.attachments.sole).to have_attributes(file_type: 'image')
      expect(shown.attachments.sole.file).to be_attached
    end

    it 'says where to see an image that could not be copied' do
      stub_request(:get, picture).to_return(status: 404)

      take_in('7300000000000000602', type: 'IMAGE', content: { url: picture })

      expect(tiktok_conversation.messages.sole.content).to include('TikTok Shop Seller Center')
      expect(tiktok_conversation.messages.sole.attachments).to be_empty
    end

    it 'shows product, order, delivery and return cards as a line with the card' do
      take_in('7300000000000000701', type: 'PRODUCT_CARD', content: { product_id: '1729000000000000001' })
      take_in('7300000000000000702', type: 'BUYER_ENTER_FROM_ORDER', content: { order_id: '5760000000000000001' })
      take_in('7300000000000000703', type: 'LOGISTICS_CARD', content: { order_id: '5760000000000000002', package_id: '1150000000000000001' })
      take_in('7300000000000000704', type: 'RETURN_REFUND_CARD', content: { order_id: '5760000000000000003', sku_id: '1729000000000000009' })
      take_in('7300000000000000705', type: 'VIDEO', content: { url: 'https://videos.example.com/clip', cover: 'https://videos.example.com/cover' })

      shown = tiktok_conversation.messages.order(:id).map { |one| [one.content, Inclamo::TiktokShop::Mapping.card(one)] }
      expect(shown).to eq(
        [['Product card: TikTok product 1729000000000000001', { 'type' => 'product', 'id' => '1729000000000000001' }],
         ['The buyer came from TikTok order 5760000000000000001', { 'type' => 'order', 'id' => '5760000000000000001' }],
         ['Delivery card: TikTok order 5760000000000000002', { 'type' => 'order', 'id' => '5760000000000000002' }],
         ['Return or refund card: TikTok order 5760000000000000003', { 'type' => 'order', 'id' => '5760000000000000003' }],
         ['[A video. It can be watched in TikTok Shop Seller Center.]', nil]]
      )
    end

    it "writes the lines in the account's language" do
      account.update!(locale: 'uk')

      take_in('7300000000000000706', type: 'ORDER_CARD', content: { order_id: '5760000000000000004' })

      expect(tiktok_conversation.messages.sole.content).to eq('Картка замовлення: замовлення TikTok 5760000000000000004')
    end
  end

  describe 'notifications that bring no message' do
    it 'leaves alone a shop that is not connected here, and a notification of another kind' do
      expect(described_class.notification(notification('7300000000000000801').merge('shop_id' => '7495999999999999999'))).to eq(:unknown_shop)
      expect(described_class.notification(notification('7300000000000000802').merge('type' => 1))).to eq(:ignored)

      connection.revoke!
      expect(take_in('7300000000000000803')).to eq(:unknown_shop)
      expect(Inclamo::TiktokShopMessageKey.count).to eq(0)
    end

    it "reads a conversation again when TikTok says an agent joined or left it, the buyer's messages oldest first" do
      stub_conversation
      stub_request(:get, %r{\A#{api}/customer_service/202309/conversations/#{thread_id}/messages\?})
        .to_return(ok('next_page_token' => '', 'messages' => [
                        message('7300000000000000902', role: 'BUYER', content: { content: 'Second' }, at: 1.minute.ago.to_i)
                          .merge('id' => '7300000000000000902'),
                        message('7300000000000000901', role: 'BUYER', content: { content: 'First' }, at: 2.minutes.ago.to_i)
                          .merge('id' => '7300000000000000901')
                      ]))

      result = described_class.notification('type' => 13, 'tts_notification_id' => '7320000000000000913', 'shop_id' => connection.shop_id,
                                            'data' => { 'conversation_id' => thread_id, 'create_time' => Time.current.to_i })

      expect(result).to eq(:synced)
      expect(tiktok_conversation.messages.order(:created_at).pluck(:content)).to eq(%w[First Second])
    end
  end

  describe "the seller's authorization" do
    let(:shops) { %r{\A#{api}/authorization/202309/shops\?} }
    let(:refresh) { %r{\Ahttps://auth\.tiktok-shops\.com/api/v2/token/refresh\?} }
    let(:listed) { ok('shops' => [{ 'id' => connection.shop_id, 'cipher' => 'ROW_shop-cipher-for-specs' }]) }

    def deauthorization
      described_class.notification('type' => 6, 'tts_notification_id' => '7320000000000000006', 'shop_id' => connection.shop_id,
                                   'timestamp' => Time.current.to_i, 'data' => { 'message' => 'The seller cancelled the authorization.' })
    end

    def renewed
      ok('access_token' => 'renewed-access-token-for-specs', 'access_token_expire_in' => 7.days.from_now.to_i,
         'refresh_token' => 'renewed-refresh-token-for-specs', 'refresh_token_expire_in' => 300.days.from_now.to_i, 'user_type' => 0)
    end

    it 'revokes the connection once TikTok confirms the token no longer reaches the shop, even renewed' do
      connect_ai_agent(account, [inbox])
      stub_conversation
      take_in('7300000000000000101')
      stub_request(:get, shops).to_return(refused(105_002))
      renewal = stub_request(:get, refresh).to_return(renewed)

      expect(deauthorization).to eq(:revoked)

      expect(renewal).to have_been_requested.once
      expect(connection.reload).to have_attributes(status: 'revoked', last_error: 'seller_deauthorization', access_token: nil, refresh_token: nil)
      expect(tiktok_conversation.status).to eq('open')
      expect(take_in('7300000000000000102')).to eq(:unknown_shop)
    end

    it 'renews an access token that ran out, and keeps the shop TikTok still lists for the new one' do
      connection.update!(access_token_expires_at: 1.hour.ago)
      stub_request(:get, shops).to_return(refused(105_002)).then.to_return(listed)
      stub_request(:get, refresh).to_return(renewed)

      expect(deauthorization).to eq(:not_confirmed)

      expect(connection.reload).to have_attributes(status: 'connected', access_token: 'renewed-access-token-for-specs', last_error: nil)
    end

    it 'stops the shop when TikTok refuses the renewal too' do
      stub_request(:get, shops).to_return(refused(105_002))
      stub_request(:get, refresh).to_return(refused(105_002))

      expect(deauthorization).to eq(:revoked)

      expect(connection.reload).to have_attributes(status: 'revoked', last_error: 'seller_deauthorization', access_token: nil, refresh_token: nil)
    end

    it 'leaves the shop connected, and asks to try again, when the renewal cannot be made now' do
      stub_request(:get, shops).to_return(refused(105_002))
      stub_request(:get, refresh).to_return(status: 503, body: '')

      expect { deauthorization }.to raise_error(Inclamo::TiktokShop::Error::Unavailable)

      expect(connection.reload).to have_attributes(status: 'connected', access_token: 'tiktok-access-token-for-specs')
    end

    it 'keeps the connection while TikTok still lists the shop for its token' do
      stub_request(:get, shops).to_return(listed)

      expect(deauthorization).to eq(:not_confirmed)
      expect(connection.reload).to have_attributes(status: 'connected', access_token: 'tiktok-access-token-for-specs')
    end

    it 'warns, and keeps working, when the authorization runs out soon' do
      result = described_class.notification('type' => 7, 'tts_notification_id' => '7320000000000000007', 'shop_id' => connection.shop_id,
                                            'data' => { 'message' => 'The authorization expires soon.' })

      expect(result).to eq(:expiring)
      expect(connection.reload).to have_attributes(status: 'connected', last_error: 'authorization_expiring',
                                                   access_token: 'tiktok-access-token-for-specs')
    end
  end
end
