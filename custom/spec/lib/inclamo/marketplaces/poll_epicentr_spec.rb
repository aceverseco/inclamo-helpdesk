# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/epicentr_shop')

# A shop on Epicentr from its answers to the conversations (capability
# epicentr-order-comments): who is on the other side, what of an order is kept,
# and what Epicentr may do that the list, the reading and the filing have to
# stand together.
RSpec.describe Inclamo::Marketplaces::Poll do
  include_context 'with a shop on Epicentr'

  # Nobody's name, phone or address may be found, wherever it would stand.
  def kept_of_the_shop
    keys = Inclamo::MarketplaceMessageKey.where(thread_id: shop.threads.select(:id))
    [account.conversations, account.messages, account.contacts, shop.threads, keys].map { |rows| rows.map(&:attributes) }.to_json
  end

  {
    'en' => ['Epicentr operator', "Comments on order 1000000001. An operator of Epicentr's call centre is on the other side. " \
                                  'The buyer does not see this conversation.'],
    'uk' => ['Оператор Епіцентру', 'Коментарі до замовлення 1000000001. На тому боці оператор кол-центру Епіцентру. Покупець не бачить цієї розмови.']
  }.each do |locale, (contact, line)|
    it "says who is on the other side, and keeps nothing of the buyer (#{locale})" do
      account.update!(locale: locale)
      comments_on(1, 'Is it ready?')

      poll

      expect(lines.map { |one| [one.message_type, one.content] }).to eq([['activity', line], ['incoming', 'Is it ready?']])
      expect(lines.last.content_attributes).to eq('inclamo_author' => { 'id' => '42', 'name' => 'Olena Operator' })
      expect(conversation.contact).to have_attributes(name: contact, phone_number: nil, email: nil, custom_attributes: {})
      expect(dialog.subject).to have_attributes(type: 'order', id: '1000000001', title: nil, url: nil)
      EpicentrOrders::BUYERS.each { |word| expect(kept_of_the_shop).not_to include(word) }
    end
  end

  it 'has one contact for all orders, and leaves it the name a person gave' do
    comments_on(1, 'Is it ready?')
    poll
    conversation.contact.update!(name: 'The call centre')
    comments_on(2, 'And this one?')
    comments_on(1, 'Hello?')

    poll

    expect([conversation.contact_id, conversation(2).contact_id]).to eq([account.contacts.sole.id] * 2)
    expect(account.contacts.sole.name).to eq('The call centre')
  end

  it 'makes no conversation of an order with a note of its buyer alone, or whose comments are older than the connection' do
    epicentr_orders << epicentr_order(1, now - 2.hours)
    comments_on(2, 'Long ago', at: now - 3.days)
    epicentr_orders.last[:createdAt] = epicentr_time(now - 4.days)

    3.times { poll }

    expect(shop.inbox.conversations).to be_empty
    expect(shop.threads.pluck(:external_id)).to eq([epicentr_id(2)])
  end

  it 'files a comment once, two equal ones of one second as two, however often it is read' do
    2.times { comments_on(1, 'Is it ready?') }
    poll
    comments_on(1, 'Hello?')
    3.times { poll }

    expect(shown.map(&:last)).to eq(['Is it ready?', 'Is it ready?', 'Hello?'])
  end

  # A comment may be written before the first reading comes to its order, which is
  # therefore looked into like each other one that has comments.
  it 'brings in a comment on an old order that was written a minute after the shop was connected' do
    shop.update!(started_at: now, connected_at: now)
    epicentr_orders << epicentr_order(1, now - 10.days, comments: [epicentr_comment('Old', now - 9.days)])
    comments_on(1, 'Is it ready?', at: now + 1.minute)

    poll(after: 2.minutes)

    expect(shown.map(&:last)).to eq(['Old', 'Is it ready?'])
  end

  it 'reads the first comment on a new order before the many orders the first reading found' do
    epicentr_orders.concat(Array.new(120) { |n| epicentr_order(n + 1, now - 10.days - n.hours, comments: [epicentr_comment('Old', now - 9.days)]) })
    poll
    expect(shop.threads.waiting.count).to be > 60
    comments_on(200, 'Is it ready?')

    poll

    expect(shown(200).map(&:last)).to eq(['Is it ready?'])
    expect(shop.threads.waiting).to be_present
  end

  it 'goes on reading the other orders while neither the list nor the comments of a new one come' do
    epicentr_orders.concat(Array.new(120) { |n| epicentr_order(n + 1, now - 10.days - n.hours, comments: [epicentr_comment('Old', now - 9.days)]) })
    poll
    comments_on(200, 'Is it ready?')
    stub_request(:get, %r{\A#{EpicentrOrders::HOST}/v2/oms/orders/#{epicentr_id(200)}/comments}).to_return(status: 500)
    poll
    expect(shop.threads.waiting.count).to be > 1
    stub_request(:get, EpicentrOrders::ORDERS_URL).with(query: hash_including({})).to_return(status: 500)

    2.times { poll(after: 20.minutes) }

    expect(shop.threads.waiting.pluck(:external_id)).to eq([epicentr_id(200)])
  end

  # What a reading has found stays found when it is interrupted: it goes on from
  # there, and the comments written meanwhile come in.
  it 'loses no comment while the first reading of many orders is interrupted' do
    epicentr_orders.concat(Array.new(250) { |n| epicentr_order(n + 1, now - 10.days - n.hours, comments: [epicentr_comment('Old', now - 9.days)]) })
    behind = stub_request(:get, EpicentrOrders::ORDERS_URL).with(query: hash_including('cursor')).to_return(status: 500)
    poll
    expect(shop.feeds.sole).to have_attributes(baseline_at: nil, failures: 1)

    comments_on(5, 'Is it ready?', at: now + 10.minutes)
    comments_on(150, 'And this one?', at: now + 10.minutes)
    poll(after: 20.minutes)
    remove_request_stub(behind)
    6.times { poll(after: 20.minutes) }

    expect(shop.inbox.conversations.count).to eq(2)
    expect(shown(5).map(&:last)).to eq(['Old', 'Is it ready?'])
    expect(shown(150).map(&:last)).to eq(['Old', 'And this one?'])
    expect(shop.threads.waiting).to be_empty
  end

  { 'Epicentr refuses its next page' => [400, 20.minutes], 'nobody comes back to it for a day' => [500, 25.hours] }.each do |how, (status, away)|
    it "loses no comment where #{how} in the middle of the first reading" do
      epicentr_orders.concat(Array.new(250) { |n| epicentr_order(n + 1, now - 10.days - n.hours, comments: [epicentr_comment('Old', now - 9.days)]) })
      behind = stub_request(:get, EpicentrOrders::ORDERS_URL).with(query: hash_including('cursor')).to_return(status: status, body: '{}')
      poll
      comments_on(5, 'Is it ready?')
      comments_on(150, 'And this one?')

      poll(after: away)
      remove_request_stub(behind)
      4.times { poll }

      expect(shown(5).map(&:last)).to eq(['Old', 'Is it ready?'])
      expect(shown(150).map(&:last)).to eq(['Old', 'And this one?'])
      expect(shop.inbox.conversations.count).to eq(2)
      expect(shop.threads.waiting).to be_empty
    end
  end

  it 'brings new comments while a further page of the first reading keeps failing, and those behind it once it comes' do
    epicentr_orders.concat(Array.new(250) { |n| epicentr_order(n + 1, now - 10.days - n.hours, comments: [epicentr_comment('Old', now - 9.days)]) })
    far = epicentr_cursor(epicentr_orders[150])
    behind = stub_request(:get, EpicentrOrders::ORDERS_URL)
             .with(query: hash_including('cursor')) { |request| Rack::Utils.parse_query(request.uri.query)['cursor'] < far }.to_return(status: 500)
    poll
    comments_on(300, 'Is it ready?')
    [5, 150].each { |number| comments_on(number, 'And this one?') }

    6.times { poll(after: 20.minutes) }

    expect(shown(300).map(&:last)).to eq(['Is it ready?'])
    expect([shown(5), shown(150)].map { |lines| lines.map(&:last) }).to eq([['Old', 'And this one?']] * 2)
    expect(shop.problem).to eq('no_answer')

    comments_on(250, 'Hello?')
    remove_request_stub(behind)
    8.times { poll }
    expect(shown(250).map(&:last)).to eq(['Old', 'Hello?'])
    expect(shop.inbox.conversations.count).to eq(4)
    expect(shop.threads.waiting).to be_empty
    expect(shop.problem).to be_nil
  end

  # The number of them comes with the list of orders, and the comments with
  # another call.
  describe 'a comment that is counted before the order shows it' do
    def counted(number, count)
      epicentr_orders.find { |one| one[:id] == epicentr_id(number) }[:commentsCount] = count
    end

    it 'comes in with the next reading, also as the first one of its order' do
      comments_on(1, 'Is it ready?')
      counted(1, 2)
      epicentr_orders << epicentr_order(2, now - 2.hours, commentsCount: 1)

      poll

      expect(shown).to eq([['incoming', 'Is it ready?']])
      expect(conversation(2)).to be_nil
      expect(shop.problem).to eq('dialog_unreadable')
      comments_on(1, 'Hello?')
      comments_on(2, 'And this one?')
      poll
      expect([shown.last, shown(2)]).to eq([['incoming', 'Hello?'], [['incoming', 'And this one?']]])
      expect(shop.problem).to be_nil
    end

    it 'is not waited for where it never comes, and keeps neither a reply of the AI agent nor the next comment' do
      connect_ai_agent(account, [shop.inbox])
      comments_on(1, 'Is it ready?')
      counted(1, 2)
      poll

      expect(leave(reply('It is', sender: shop.inbox.agent_bot))).to be_sent
      counted(1, 3)
      poll
      expect(shop.threads.waiting).to be_empty
      expect(shop.problem).to be_nil

      comments_on(1, 'Good')
      counted(1, 4)
      poll
      expect(shown).to eq([['incoming', 'Is it ready?'], ['outgoing', 'It is'], %w[incoming Good]])
      expect(shop.problem).to be_nil
    end
  end

  it 'goes on trying to read an order that is gone, names the trouble, and reads the others meanwhile' do
    comments_on(1, 'Is it ready?')
    answer = stub_request(:get, %r{/v2/oms/orders/#{epicentr_id(1)}/comments}).to_return(status: 404, body: '{}')
    comments_on(2, 'And this one?')

    poll

    expect(shop.problem).to eq('dialog_unreadable')
    expect(shown(2)).to eq([['incoming', 'And this one?']])
    remove_request_stub(answer)
    poll
    expect(shown).to eq([['incoming', 'Is it ready?']])
    expect(shop.problem).to be_nil
  end

  it 'passes over a comment that makes no sense, and goes on' do
    comments_on(1, 'Is it ready?')
    comments_on(1, { html: 'x' }, at: now + 1)
    comments_on(1, 'Hello?', at: now + 2)

    4.times { poll }

    expect(shown).to eq([['incoming', 'Is it ready?'], ['activity', '[One message could not be read. See it on Epicentr.]'], ['incoming', 'Hello?']])
    expect(shop.problem).to eq('message_passed_over')
  end

  # Neither had an order when it was connected, so nothing told whose they are.
  it 'stops the second token of a company once an order with comments says whose shop it is' do
    second = shop_on_epicentr('mp_second-token', connected_at: now - 1.hour)
    poll
    comments_on(1, 'Is it ready?')

    poll(second)
    expect(second).to have_attributes(status: 'connected', external_account_id: EpicentrOrders::COMPANY)
    poll

    expect(shop).to have_attributes(status: 'connected', external_account_id: EpicentrOrders::COMPANY)
    expect(second.reload).to have_attributes(status: 'refused', problem: 'connected_elsewhere', external_account_id: nil)
    expect(shown).to eq([['incoming', 'Is it ready?']])
  end

  it 'does not take one of several companies for the shop' do
    comments_on(1, 'Is it ready?')
    comments_on(2, 'And this one?')
    epicentr_orders.last[:companyId] = 'dec9761c-0000-403f-a01a-000000000002'

    poll

    expect(shop).to have_attributes(status: 'connected', external_account_id: nil)
  end
end
