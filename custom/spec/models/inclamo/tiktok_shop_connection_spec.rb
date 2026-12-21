# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::TiktokShopConnection do
  it 'keeps the tokens encrypted at rest and never prints them' do
    record = create(:inclamo_tiktok_shop_connection)
    row = described_class.connection.select_one("SELECT access_token, refresh_token FROM inclamo_tiktok_shop_connections WHERE id = #{record.id}")

    expect(row['access_token']).not_to include('tiktok-access-token-for-specs')
    expect(row['refresh_token']).not_to include('tiktok-refresh-token-for-specs')
    expect(record.reload.access_token).to eq('tiktok-access-token-for-specs')
    expect(record.refresh_token).to eq('tiktok-refresh-token-for-specs')
    expect(record.inspect).not_to include('tiktok-access-token-for-specs')
  end

  it 'is refused with tokens on an installation without encryption keys' do
    allow(Chatwoot).to receive(:encryption_configured?).and_return(false)

    record = build(:inclamo_tiktok_shop_connection)

    expect(record).not_to be_valid
    expect(record.errors[:base].join).to include('encryption')
  end

  describe 'a shop in one account at a time' do
    let!(:first) { create(:inclamo_tiktok_shop_connection, shop_id: '7495000000000000777') }

    it 'refuses the same shop connected in a second account' do
      second = build(:inclamo_tiktok_shop_connection, shop_id: '7495000000000000777')

      expect(second).not_to be_valid
      expect(second.errors.details[:shop_id]).to include(error: :connected_elsewhere)
      expect { second.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'lets the shop be connected again elsewhere once it is disconnected' do
      first.disconnect!

      expect(create(:inclamo_tiktok_shop_connection, shop_id: '7495000000000000777')).to be_connected
      expect(described_class.active_for_shop('7495000000000000777').account_id).not_to eq(first.account_id)
    end

    it 'keeps one row per shop in an account' do
      again = build(:inclamo_tiktok_shop_connection, account: first.account, shop_id: '7495000000000000777', status: 'revoked',
                                                     access_token: nil, refresh_token: nil)

      expect(again).not_to be_valid
    end
  end

  describe 'stopping' do
    let(:account) { create(:account) }
    let(:connection) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
    let(:bot) { create(:agent_bot, account: account) }
    let!(:pending_one) do
      create(:agent_bot_inbox, inbox: connection.inbox, agent_bot: bot)
      create(:conversation, account: account, inbox: connection.inbox, status: :pending)
    end

    it 'erases the tokens on revoke, and hands the pending conversations to the team' do
      connection.revoke!('seller_deauthorization')

      connection.reload
      expect(connection).to be_revoked
      expect([connection.access_token, connection.refresh_token, connection.access_token_expires_at, connection.refresh_token_expires_at]).to all(be_nil)
      expect(connection.disconnected_at).to be_present
      expect(connection.last_error).to eq('seller_deauthorization')
      expect(pending_one.reload).to be_open
      expect(described_class.active_for_shop(connection.shop_id)).to be_nil
    end

    it 'erases the tokens on disconnect' do
      connection.disconnect!

      expect(connection.reload).to be_disconnected
      expect(connection.access_token).to be_nil
      expect(pending_one.reload).to be_open
    end

    it 'disconnects the shop when its inbox is deleted' do
      inbox = connection.inbox

      inbox.destroy!

      connection.reload
      expect(connection).to be_disconnected
      expect(connection.inbox_id).to be_nil
      expect(connection.access_token).to be_nil
      expect(connection.last_error).to eq('inbox_deleted')
    end
  end

  it 'takes a new grant' do
    record = create(:inclamo_tiktok_shop_connection)
    grant = Inclamo::TiktokShop::Token::Grant.new(access_token: 'renewed-access-token-for-specs', access_token_expires_at: 7.days.from_now,
                                                  refresh_token: 'renewed-refresh-token-for-specs', refresh_token_expires_at: 60.days.from_now,
                                                  seller_base_region: 'GB', granted_scopes: [])

    record.apply_grant!(grant)

    expect(record.reload.access_token).to eq('renewed-access-token-for-specs')
    expect(record.granted_scopes).to include('seller.customer_service')
  end
end
