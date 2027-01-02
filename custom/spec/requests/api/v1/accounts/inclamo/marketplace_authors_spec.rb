# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/epicentr_shop')

# Who writes for a shop on a platform that does not say it: what the page is
# told, and an administrator's word (capability epicentr-order-comments).
RSpec.describe 'Marketplace authors', type: :request do
  include_context 'with a shop on Epicentr'

  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:comment) { lines.second }

  before do
    comments_on(1, 'Is it ready?')
    poll
  end

  def mark(message_id: comment.id, user: admin, connection: shop, within: account, **params)
    put "/api/v1/accounts/#{within.id}/inclamo/marketplaces/connections/#{connection.id}/authors",
        params: { message_id: message_id, **params }, headers: user.create_new_auth_token, as: :json
    [response.status, response.parsed_body]
  end

  def panel(user: admin)
    create(:inbox_member, inbox: shop.inbox, user: user) unless InboxMember.exists?(inbox: shop.inbox, user: user)
    get "/api/v1/accounts/#{account.id}/inclamo/shopify/conversations/#{conversation.display_id}/panel", headers: user.create_new_auth_token
    response.parsed_body['marketplace']
  end

  def sides
    panel['authors'].map { |one| one.values_at('name', 'shop') }
  end

  it 'names those who write in the conversation, each by a message of his, to an administrator and to an agent' do
    comments_on(1, 'Hello?')
    comments_on(1, 'Yes?', userId: '8', firstName: nil, lastName: nil)
    comments_on(2, 'Another order', userId: '9', firstName: 'Lee')
    poll

    [admin, agent].each do |user|
      expect(panel(user: user))
        .to eq('platform' => 'epicentr', 'title' => 'Epicentr', 'counterpart' => 'platform_operator', 'connection_id' => shop.id,
               'subject' => { 'type' => 'order', 'id' => '1000000001', 'title' => nil, 'url' => nil },
               'authors' => [{ 'message_id' => lines[2].id, 'name' => 'Olena Operator', 'shop' => false },
                             { 'message_id' => lines[3].id, 'name' => '8', 'shop' => false }])
    end
  end

  it "takes an administrator's word, and takes it back" do
    expect(mark(shop: true)).to eq([200, { 'name' => 'Olena Operator', 'shop' => true }])
    expect(sides).to eq([['Olena Operator', true]])

    expect(mark(shop: false)).to eq([200, { 'name' => 'Olena Operator', 'shop' => false }])
    expect(sides).to eq([['Olena Operator', false]])
  end

  it 'refuses an agent, and changes nothing' do
    status, body = mark(shop: true, user: agent)

    expect([status, body['error']]).to eq([403, 'forbidden'])
    expect(sides).to eq([['Olena Operator', false]])
  end

  it 'does not find a message without an author, one of our own, or none' do
    message = leave(reply('Tomorrow'))

    [lines.first.id, message.id, 0, 'x', nil].each { |id| expect(mark(message_id: id, shop: true).first).to eq(404), "for #{id.inspect}" }
    expect(shop.reload.options.to_h[Inclamo::Marketplaces::Authors::OPTION].pluck('marked')).to eq([nil])
  end

  it 'does not find a message of another account, nor its shop' do
    other = shop_on_epicentr('mp_other-token')
    stranger = create(:user, account: other.account, role: :administrator)

    expect(mark(shop: true, user: stranger, within: other.account, connection: other).first).to eq(404)
    expect(mark(shop: true, user: stranger, within: other.account).first).to eq(404)
    expect([shop, other].map { |one| one.reload.options }).to all(be_blank)
  end

  # Whoever sends a message through the API can put anything into it.
  it 'does not take the author of a message that did not come from the platform' do
    forged = create(:message, account: account, inbox: shop.inbox, conversation: conversation, message_type: :incoming,
                              content_attributes: { inclamo_author: { id: '99', name: 'Nobody' } })

    expect(mark(message_id: forged.id, shop: true).first).to eq(404)
    expect(sides).to eq([['Olena Operator', false]])
  end

  it 'asks for a yes or a no' do
    [{}, { shop: nil }, { shop: 'true' }, { shop: 1 }].each do |params|
      status, body = mark(**params)

      expect([status, body.values_at('error', 'field')]).to eq([422, %w[field_missing shop]]), "for #{params}"
    end
    expect(shop.reload.options).to be_blank
  end

  it 'has nobody to mark where the platform says who writes' do
    prom = create(:inclamo_marketplace_connection, :with_inbox, account: account)
    thread = create(:inclamo_marketplace_thread, connection: prom)
    message = create(:message, account: account, inbox: prom.inbox, content_attributes: { inclamo_author: { id: '7' } })
    create(:inclamo_marketplace_message_key, thread: thread, chatwoot_message_id: message.id)

    expect(mark(message_id: message.id, shop: true, connection: prom).first).to eq(404)
  end
end
