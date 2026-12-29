# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

# What the page and the AI agent are told of a conversation of a marketplace's
# shop: who is on the other side and what it is about. Every name and number is
# made up.
RSpec.describe 'Marketplace conversations', type: :request do
  include AiServiceStubs

  include_context 'with the test marketplace'

  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:shop) { create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: shop.inbox) }
  let(:about) { { subject_type: 'order', subject_id: '7001', subject_url: 'https://my.prom.ua/cms/order/edit/7001' } }
  let(:order) { { 'type' => 'order', 'id' => '7001', 'title' => nil, 'url' => 'https://my.prom.ua/cms/order/edit/7001' } }

  def dialog(**about)
    create(:inclamo_marketplace_thread, connection: shop, site: 'prom', conversation: conversation, **about)
  end

  def panel(of = conversation)
    create(:inbox_member, inbox: of.inbox, user: agent) unless InboxMember.exists?(inbox: of.inbox, user: agent)
    get "/api/v1/accounts/#{account.id}/inclamo/shopify/conversations/#{of.display_id}/panel", headers: agent.create_new_auth_token
    response.parsed_body
  end

  describe 'the panel' do
    it 'names the platform and the order, and nothing of the connected store' do
      create(:inclamo_shopify_connection, account: account)
      dialog(**about)

      body = panel

      expect(body).to include('state' => 'marketplace', 'viewer' => be_a(Hash), 'can' => be_a(Hash), 'connection' => include('connected' => true),
                              'marketplace' => { 'platform' => 'prom', 'title' => 'Prom.ua', 'counterpart' => 'buyer', 'subject' => order })
      expect(body).not_to include('orders', 'customer')
    end

    it 'names the site the dialog is on, where one key opens two' do
      dialog(site: 'bigl')

      expect(panel['marketplace']).to eq('platform' => 'prom', 'title' => 'Bigl', 'counterpart' => 'buyer', 'subject' => nil)
    end

    it 'has no subject where the dialog is about nothing, or is not there' do
      expect(panel['marketplace']).to include('title' => 'Prom.ua', 'subject' => nil)
      dialog
      expect(panel['marketplace']).to include('title' => 'Prom.ua', 'subject' => nil)
    end

    it 'names a platform this version does not know' do
      shop.update_columns(platform: 'no-such-market')

      expect(panel).to include('state' => 'marketplace', 'marketplace' => { 'platform' => 'no-such-market', 'title' => 'no-such-market',
                                                                            'counterpart' => nil, 'subject' => nil })
    end

    it 'says nothing of a marketplace in another inbox' do
      other = create(:conversation, account: account)

      expect(panel(other)).to include('state' => 'not_connected').and(satisfy { |body| body.exclude?('marketplace') })
    end
  end

  describe 'what the AI agent reads' do
    let(:record) { connect_ai_agent(account, [shop.inbox, create(:inbox, account: account)]) }

    def read(of = conversation)
      bot = AgentBot.find(record.agent_bot_id)
      get "/api/v1/accounts/#{account.id}/inclamo/ai/conversations/#{of.display_id}/messages",
          headers: { 'api_access_token' => bot.access_token.token }, as: :json
      response.parsed_body
    end

    it 'names the channel, the buyer as the other side, and the order' do
      dialog(**about)

      expect(read).to include('channel' => 'prom', 'counterpart' => 'buyer', 'subject' => order)
    end

    it 'names the channel of a dialog on Bigl by that site, with the buyer as the other side' do
      dialog(site: 'bigl', **about)

      expect(read).to include('channel' => 'bigl', 'counterpart' => 'buyer', 'subject' => order,
                              'channel_rules' => { 'text_limit' => 2000, 'links' => true, 'contacts' => true, 'forbidden' => [] })
    end

    it 'says what the platform takes in a reply, and nothing where the platform is not known any more' do
      dialog
      expect(read['channel_rules']).to eq('text_limit' => 2000, 'links' => true, 'contacts' => true, 'forbidden' => [])

      shop.update_columns(platform: 'test')
      expect(read['channel_rules']).to eq('text_limit' => 100, 'links' => false, 'contacts' => false, 'forbidden' => ['<'])

      shop.update_columns(platform: 'no-such-market')
      expect(read).to include('channel_rules' => nil, 'counterpart' => nil)
    end

    it "names the platform's operator where the dialogs are with him, and no subject where there is none" do
      test_market.other_side = :platform_operator
      shop.update_columns(platform: 'test')
      dialog

      expect(read).to include('channel' => 'test', 'counterpart' => 'platform_operator', 'subject' => nil)
    end

    it 'has nothing new in a conversation of another inbox' do
      other = create(:conversation, account: account, inbox: Inbox.find(record.inbox_ids.last))

      expect(read(other).keys).to eq(%w[id channel status inbox_id priority labels shopper_files messages])
    end
  end

  # A platform with bans, whose dialogs are about products too.
  describe 'a conversation of a shop on Rozetka' do
    let(:shop) { create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, account: account, platform: 'rozetka') }
    let(:product) { { 'type' => 'product', 'id' => '200001', 'title' => 'Desk lamp', 'url' => 'https://rozetka.com.ua/ua/200001/p200001/' } }

    before do
      about = { subject_type: 'product', subject_id: '200001', subject_title: 'Desk lamp', subject_url: product['url'] }
      create(:inclamo_marketplace_thread, connection: shop, conversation: conversation, **about)
    end

    it 'names Rozetka and the product in the panel' do
      expect(panel['marketplace']).to eq('platform' => 'rozetka', 'title' => 'Rozetka', 'counterpart' => 'buyer', 'subject' => product)
    end

    it 'tells the AI agent the channel, the product and what Rozetka forbids' do
      bot = AgentBot.find(connect_ai_agent(account, [shop.inbox]).agent_bot_id)
      get "/api/v1/accounts/#{account.id}/inclamo/ai/conversations/#{conversation.display_id}/messages",
          headers: { 'api_access_token' => bot.access_token.token }, as: :json

      expect(response.parsed_body).to include('channel' => 'rozetka', 'counterpart' => 'buyer', 'subject' => product)
      expect(response.parsed_body['channel_rules'])
        .to eq('text_limit' => 4000, 'links' => false, 'contacts' => false, 'forbidden' => ['<->', '->', '<-', '=>', '>=', '<=', '=', '+', '<', '>'])
    end
  end

  describe 'the settings page' do
    def shown
      shop.note_troubles!
      get "/api/v1/accounts/#{account.id}/inclamo/marketplaces/connections", headers: admin.create_new_auth_token
      response.parsed_body['connections'].sole.slice('problem', 'problem_at', 'problem_dialog')
    end

    it 'names the conversation of a dialog that cannot be read, where it has one' do
      freeze_time
      create(:inclamo_marketplace_thread, connection: shop, failures: 1)
      expect(shown).to eq('problem' => 'dialog_unreadable', 'problem_at' => Time.current.as_json, 'problem_dialog' => nil)

      dialog(failures: 2)
      expect(shown).to include('problem' => 'dialog_unreadable', 'problem_dialog' => conversation.display_id)
    end

    it 'names the conversation a message was passed over in, and no conversation for a trouble of the whole shop' do
      create(:inclamo_marketplace_message_key, thread: dialog(read_marker: '9', seen_marker: '9'), kind: 'skipped', reason: 'passed_over')
      expect(shown).to include('problem' => 'message_passed_over', 'problem_dialog' => conversation.display_id)

      shop.feeds.first.update!(problem: 'no_answer')
      expect(shown).to include('problem' => 'no_answer', 'problem_dialog' => nil)
    end

    it 'names the right the role of a Rozetka key lacks' do
      other = create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, account: account, platform: 'rozetka')
      other.feeds.first.update!(problem: 'right_missing')
      other.note_troubles!

      get "/api/v1/accounts/#{account.id}/inclamo/marketplaces/connections", headers: admin.create_new_auth_token

      expect(response.parsed_body['connections'].sole).to include('platform' => 'rozetka', 'problem' => 'right_missing',
                                                                  'problem_right' => 'Messages with buyers')
    end
  end
end
