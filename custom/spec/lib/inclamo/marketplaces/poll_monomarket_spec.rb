# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/monomarket_shop')

# A shop's support requests from monomarket's list to the conversations
# (capability monomarket-support), in both languages of the team.
RSpec.describe Inclamo::Marketplaces::Poll do
  include_context 'with a connected shop on monomarket'

  def about(order: nil, product: nil)
    { orderNumber: order, merchantOrderNumber: nil, productId: product }
  end

  words = {
    en: { contact: 'monomarket support', closed: 'monomarket closed this request.', written_on: 'monomarket',
          opening: "A request in monomarket's support. Its employee writes here, and the buyer does not see this conversation." },
    uk: { contact: 'Підтримка monoмаркету', closed: 'monoмаркет закрив це звернення.', written_on: 'monomarket',
          opening: 'Звернення в підтримку monoмаркету. Тут пише її працівник, а покупець цієї розмови не бачить.' }
  }

  words.each do |language, said|
    it "says who is on the other side, whose the words are and that the request was closed (#{language})" do
      account.update!(locale: language)
      tickets << ticket('1', title: 'Не надійшло замовлення', context: about(order: '88120045'),
                             messages: [message(1, now - 50, text: 'Коли відправите?', authorName: 'Alex Example'),
                                        message(2, now - 40, text: 'Сьогодні', sender: 'MERCHANT', authorName: 'Kim Example')])
      poll

      expect(lines).to eq([['activity', said[:opening]], ['incoming', 'Коли відправите?'], ['outgoing', 'Сьогодні']])
      expect(conversation.contact.name).to eq(said[:contact])
      expect(conversation.messages.order(:id).last(2).map { |one| one.content_attributes.dig('inclamo_author', 'name') })
        .to eq(['Alex Example', 'Kim Example'])
      expect(conversation.messages.outgoing.sole.content_attributes['inclamo_written_on']).to eq(said[:written_on])
      expect(connection.threads.sole.subject.to_h).to eq(type: 'order', id: '88120045', title: 'Не надійшло замовлення', url: nil)

      tickets.sole[:messages] << message(3, now + 30, text: 'Дякуємо')
      tickets.sole[:status] = 'CLOSED'
      2.times { poll_after }

      expect(lines.last(2)).to eq([%w[incoming Дякуємо], ['activity', said[:closed]]])
      expect(conversation).to be_open
    end
  end

  it 'has one conversation for each request, also about one order, and one contact for all' do
    2.times { |n| tickets << ticket((n + 1).to_s, context: about(order: '88120045'), messages: [message(n, now - 50)]) }

    poll

    expect(%w[1 2].map { |id| lines(id).last }).to eq([['incoming', 'Text 0'], ['incoming', 'Text 1']])
    expect(connection.inbox.conversations.distinct.pluck(:contact_id).size).to eq(1)
  end

  it 'goes on in the same conversation when the request is opened again in the cabinet' do
    tickets << ticket('1', status: 'CLOSED', messages: [message(1, now - 50)])
    poll
    tickets.sole[:status] = 'OPEN'
    tickets.sole[:messages] << message(2, now + 60, sender: 'MERCHANT', text: 'Відкрийте, будь ласка') << message(3, now + 70, text: 'Слухаємо')

    poll_after

    expect(lines.drop(1)).to eq([['incoming', 'Text 1'], ['activity', 'monomarket closed this request.'],
                                 ['outgoing', 'Відкрийте, будь ласка'], %w[incoming Слухаємо]])
    expect(connection.threads.sole.closed).to be(false)
  end

  # monomarket does not promise the time of a message. Taken for as old as the
  # one before it, a new one would go in quietly with the shop's past, or not at all.
  describe 'a message without a time' do
    let(:month_ago) { (now - 30.days).iso8601 }

    it 'opens the conversation of a request that is older than the connection' do
      tickets << ticket('1', createdAt: month_ago, messages: [message(1, now - 2.days)])
      poll
      expect(conversation).to be_nil

      tickets.sole[:messages] << message(2)
      poll_after

      expect(lines.drop(1)).to eq([['incoming', 'Text 1'], ['incoming', 'Text 2']])
      expect(conversation.messages.incoming.last).to have_attributes(created_at: Time.current, status: 'sent')
      expect(conversation).to have_attributes(status: 'open', unread_incoming_messages: have_attributes(size: 1))
    end

    it 'stands below the closing after which it was written' do
      tickets << ticket('1', status: 'CLOSED', createdAt: month_ago, messages: [message(1, now - 50)])
      poll
      conversation.resolved!
      tickets.sole[:status] = 'OPEN'
      tickets.sole[:messages] << message(2)

      poll_after

      expect(lines.last(2)).to eq([['activity', 'monomarket closed this request.'], ['incoming', 'Text 2']])
      expect(conversation).to be_open
    end

    it 'comes in after the contact was erased, and nothing that was written before' do
      poll
      tickets << ticket('1', createdAt: month_ago, messages: [message(1, now - 50), message(2)])
      tickets << ticket('2', createdAt: month_ago, lastMessage: nil, messages: [message(3, now - 40), message(4)])
      poll_after
      expect(%w[1 2].map { |id| lines(id).size }).to eq([3, 3])
      Inclamo::MarketplaceThread.forget!(connection.threads)
      poll_after
      expect(%w[1 2].map { |id| conversation(id) }).to eq([nil, nil])

      tickets.each_with_index { |one, n| one[:messages] << message(n + 5) }
      poll_after

      expect(%w[1 2].map { |id| lines(id).drop(1) }).to eq([[['incoming', 'Text 5']], [['incoming', 'Text 6']]])
    end
  end

  # Without a last message a request has to be read to learn whether there is a
  # new one: two calls each, and more of them than a minute has.
  it 'reads every one of many requests that name no last message, and what is written into any of them' do
    45.times { |n| tickets << ticket(n.to_s, lastMessage: nil, messages: [message(n, now - 50)]) }
    count = -> { connection.inbox.conversations.count }

    poll
    expect(count.call).to eq(38)
    poll_after(66.seconds)
    expect(count.call).to eq(45)

    tickets.each_with_index { |one, n| one[:messages] << message(n + 100, now + 70) }
    3.times { poll_after }
    expect(connection.inbox.messages.incoming.count).to eq(90)
    expect(connection.threads.waiting.count).to eq(0)
  end

  # The time of a reading ends before all of them were read, and nothing in the
  # list shows which of them have something new.
  describe 'requests that name no last message, when monomarket is slow' do
    before do
      allow(Process).to receive(:clock_gettime).and_call_original
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { asked.size * 0.7 }
    end

    # Each was opened at another time.
    def blind(count)
      count.times { |n| tickets << ticket("b#{n}", lastMessage: nil, createdAt: (now - 1.day + n.minutes).iso8601, messages: [message(n, now - 50)]) }
    end

    # The requests whose messages the next reading asks for, in its order.
    def read_next
      asked.clear
      poll_after(66.seconds)
      asked.select { |one| one[:call] == :messages }.pluck(:id)
    end

    it 'are all read, and then each again in its turn' do
      blind(30)

      3.times { poll_after(66.seconds) }
      expect(connection.inbox.conversations.count).to eq(30)

      expect(Array.new(2) { read_next }.flatten.uniq.size).to eq(30)
    end

    it 'are read after those that show something new, the oldest of which come first' do
      blind(30)
      2.times { poll_after(66.seconds) }
      2.times { |n| tickets << ticket("new#{n}", messages: [message(n + 100, now + 200 - (n * 10))]) }

      expect(read_next.first(3)).to eq(%w[new1 new0 b21])
    end
  end

  # The support is one contact for all requests of a shop, and Chatwoot mutes a
  # conversation by blocking its contact.
  describe 'the support, muted for the sake of one request' do
    before do
      3.times { |n| tickets << ticket((n + 1).to_s, messages: [message(n + 1, now - 50)]) }
      poll
      conversation('2').resolved!
    end

    def statuses
      %w[1 2 3 4].map { |id| conversation(id)&.status }
    end

    def something_new
      tickets.second[:messages] << message(5, now + 30)
      tickets << ticket('4', messages: [message(4, now + 40)])
      poll_after
    end

    it 'ends that one, and every other goes on' do
      conversation('1').mute!
      expect(statuses).to eq(['resolved', 'resolved', 'open', nil])
      expect(conversation('3')).not_to be_muted

      something_new

      expect(statuses).to eq(%w[resolved open open open])
    end

    it 'is blocked no longer than until something new comes, whoever blocked the contact' do
      conversation('1').contact.update!(blocked: true)

      something_new

      expect(statuses).to eq(%w[open open open open])
      expect(conversation('1').contact).not_to be_blocked
    end
  end

  it 'gives up a request that is gone between the list and the reading of it' do
    tickets << ticket('1', messages: [message(1, now - 50)])
    poll
    tickets.sole[:messages] << message(2, now + 60)
    next_answers[:request].push(*[problem(404)] * 4)

    poll_after
    tickets.clear
    [61, 301].each { |wait| poll_after(wait.seconds) }

    expect(lines.last).to eq(['activity', '[One message could not be read. See it on monomarket.]'])
    expect(connection.threads.sole).not_to be_waiting
    expect(connection.problem).to eq('message_passed_over')
  end

  it 'brings after an outage every request that was opened and closed during it' do
    poll
    130.times { |n| tickets.unshift(ticket(n.to_s, status: 'CLOSED', messages: [message(n, now + n.minutes)])) }
    travel(3.hours)

    12.times { poll_after(66.seconds) }

    expect(connection.inbox.conversations.count).to eq(130)
  end

  # Every request costs two calls beside the list: the methods' own limits let
  # so many of them through in a minute, and the rest follow without a loss.
  it 'reads as many requests as the limits allow, and the rest as soon as they do' do
    60.times { |n| tickets << ticket(n.to_s, messages: [message(n, now - 50)]) }

    poll
    expect(connection.inbox.conversations.count).to eq(38)
    expect(connection.feeds.sole.next_poll_at).to be_between(now + 60, now + 66)

    poll_after(66.seconds)
    expect(connection.inbox.conversations.count).to eq(60)
    expect(connection.problem).to be_nil
    expect(calls.tally).to include(request: 60, messages: 60)
  end

  it 'stops with a key monomarket refuses, and brings what was written meanwhile with a new one' do
    tickets << ticket('1', messages: [message(1, now - 50)])
    poll
    next_answers[:list] << problem(401)
    tickets.sole[:messages] << message(2, now + 60)
    expect(poll_after).to be_refused.and(have_attributes(problem: 'key_refused'))

    change = { credentials: { 'token' => 'monomarket-second-key' }, expires_on: '2027-03-28' }
    Inclamo::Marketplaces::ReplaceCredentials.call(connection: connection, **change)
    2.times { poll_after }

    expect(lines.drop(1)).to eq([['incoming', 'Text 1'], ['incoming', 'Text 2']])
  end
end
