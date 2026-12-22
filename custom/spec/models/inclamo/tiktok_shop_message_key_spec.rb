# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::TiktokShopMessageKey do
  let(:shop) { '7495000000000000001' }

  it 'claims a message once, however it is delivered again' do
    first = described_class.claim_received(shop_id: shop, message_id: '7300000000000000001', notification_id: '7380000000000000001')

    expect(first).to be_persisted
    expect(described_class.claim_received(shop_id: shop, message_id: '7300000000000000001', notification_id: '7380000000000000002')).to be_nil
    expect(described_class.claim_received(shop_id: shop, message_id: '7300000000000000002', notification_id: '7380000000000000001')).to be_nil
    expect(described_class.claim_received(shop_id: '7495000000000000002', message_id: '7300000000000000001')).to be_persisted
  end

  it 'knows its own send by the id TikTok gave it, so the echo is not claimed' do
    pending = described_class.begin_send!(shop_id: shop, tiktok_conversation_id: '7400000000000000001', chatwoot_message_id: 42)

    expect(pending.nonce).to be_present
    pending.mark_sent!('7300000000000000003')

    expect(pending.reload).to be_sent
    expect(described_class.known?(shop_id: shop, message_id: '7300000000000000003')).to be(true)
    expect(described_class.claim_received(shop_id: shop, message_id: '7300000000000000003')).to be_nil
  end

  it 'fails to mark a send whose echo was claimed first' do
    described_class.claim_received(shop_id: shop, message_id: '7300000000000000004')
    pending = described_class.begin_send!(shop_id: shop, tiktok_conversation_id: '7400000000000000001', chatwoot_message_id: 43)

    expect { pending.mark_sent!('7300000000000000004') }.to raise_error(ActiveRecord::RecordNotUnique)
  end
end
