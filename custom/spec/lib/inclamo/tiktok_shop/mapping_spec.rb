# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::TiktokShop::Mapping do
  let(:account) { create(:account) }
  let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
  let(:buyer) { { user_id: '7000000000000000001', im_user_id: '7100000000000000001', nickname: 'Test Buyer' } }

  def conversation_for(tiktok_id, who = buyer)
    described_class.find_or_create_conversation!(connection, tiktok_conversation_id: tiktok_id, buyer: who)
  end

  describe 'the inbox' do
    it "is an API inbox named after the shop, without a webhook, marked as TikTok Shop's" do
      inbox = connection.inbox

      expect(inbox.channel).to be_a(Channel::Api)
      expect(inbox.name).to eq('Example TikTok Shop')
      expect(inbox.channel.webhook_url).to be_blank
      expect(inbox.channel.additional_attributes).to include('inclamo_channel' => 'tiktok_shop')
      expect(described_class.tiktok_inbox?(inbox)).to be(true)
      expect(described_class.connection_for(inbox)).to eq(connection)
    end

    it "is not another API inbox or another channel's" do
      other_api = create(:channel_api, account: account).inbox
      widget = create(:channel_widget, account: account).inbox

      expect(described_class.tiktok_inbox?(other_api)).to be(false)
      expect(described_class.tiktok_inbox?(widget)).to be(false)
      expect(described_class.connection_for(other_api)).to be_nil
      expect(described_class.tiktok_inbox?(nil)).to be(false)
    end

    it 'stays a TikTok Shop inbox after the shop is disconnected' do
      connection.disconnect!

      expect(described_class.tiktok_inbox?(connection.inbox)).to be(true)
      expect(described_class.connection_for_shop(connection.shop_id)).to be_nil
    end
  end

  describe 'a conversation' do
    it "is made once per TikTok conversation, with the buyer's contact and the ids where they live" do
      conversation = conversation_for('7400000000000000001')

      expect(conversation_for('7400000000000000001')).to eq(conversation)
      expect(conversation.inbox).to eq(connection.inbox)
      expect(conversation.contact_inbox.source_id).to eq('7000000000000000001')
      expect(conversation.contact.name).to eq('Test Buyer')
      expect(conversation.additional_attributes).to include(
        'tiktok_conversation_id' => '7400000000000000001', 'tiktok_shop_id' => connection.shop_id,
        'tiktok_buyer_user_id' => '7000000000000000001', 'tiktok_buyer_im_user_id' => '7100000000000000001'
      )
      expect(conversation.custom_attributes).to include('inclamo_channel' => 'tiktok_shop')
      expect(described_class.tiktok_conversation_id(conversation)).to eq('7400000000000000001')
      expect(described_class.buyer_user_id(conversation)).to eq('7000000000000000001')
      expect(described_class.buyer_im_user_id(conversation)).to eq('7100000000000000001')
    end

    it 'keeps one contact per buyer across conversations' do
      first = conversation_for('7400000000000000001')
      second = conversation_for('7400000000000000002')

      expect(second).not_to eq(first)
      expect(second.contact).to eq(first.contact)
      expect(ContactInbox.where(inbox: connection.inbox, source_id: '7000000000000000001').count).to eq(1)
    end

    it "does not answer a buyer id that is not the contact's" do
      conversation = conversation_for('7400000000000000001')
      conversation.update!(additional_attributes: conversation.additional_attributes.merge('tiktok_buyer_user_id' => '7000000000000000002'))

      expect(described_class.buyer_user_id(conversation)).to be_nil
    end

    it 'does not answer a TikTok conversation the helpdesk did not make it for, or its buyer' do
      conversation = conversation_for('7400000000000000001')
      conversation.update!(additional_attributes: conversation.additional_attributes.merge('tiktok_conversation_id' => '7400000000000000002'))

      expect(described_class.tiktok_conversation_id(conversation)).to be_nil
      expect(described_class.buyer_user_id(conversation)).to be_nil
      expect(described_class.conversation_for(connection, '7400000000000000002')).to be_nil
    end

    it "names a buyer TikTok gives no name for in the account's language" do
      account.update!(locale: 'uk')
      conversation = conversation_for('7400000000000000003', buyer.merge(nickname: ' ', user_id: '7000000000000000003'))

      expect(conversation.contact.name).to eq('Покупець TikTok Shop')
      expect(described_class.buyer_name(create(:account, locale: 'en'), nil)).to eq('TikTok Shop buyer')
    end

    it 'is no TikTok Shop conversation in another inbox' do
      other = create(:conversation, account: account)

      expect(described_class.tiktok_conversation?(other)).to be(false)
      expect(described_class.tiktok_conversation_id(other)).to be_nil
      expect(described_class.buyer_user_id(other)).to be_nil
    end

    it 'refuses ids that are not TikTok ids' do
      expect { conversation_for('../1') }.to raise_error(ArgumentError)
      expect { conversation_for('7400000000000000004', buyer.merge(user_id: 'a b')) }.to raise_error(ArgumentError)
      expect(described_class.conversation_for(connection, "1' OR '1'='1")).to be_nil
    end
  end

  describe 'cards' do
    it 'are kept on the message and read back' do
      attributes = described_class.card_attributes('order', '576000000000000001')
      message = Message.new(content_attributes: attributes)

      expect(attributes).to eq('inclamo_tiktok_card' => { 'type' => 'order', 'id' => '576000000000000001' })
      expect(described_class.card(message)).to eq('type' => 'order', 'id' => '576000000000000001')
      expect(described_class.card(Message.new(content_attributes: { 'inclamo_tiktok_card' => { 'type' => 'coupon', 'id' => '1' } }))).to be_nil
      expect(described_class.card(Message.new)).to be_nil
      expect { described_class.card_attributes('coupon', '1') }.to raise_error(ArgumentError)
    end
  end
end
