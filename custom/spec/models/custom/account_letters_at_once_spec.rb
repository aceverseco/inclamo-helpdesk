# frozen_string_literal: true

require 'rails_helper'

# Many letters of one account that go at the same moment (Custom::Account). The
# suite's stand-in for Redis has a store for each connection and shows nothing
# of it, so this asks the Redis server the suite is run with.
RSpec.describe Account do
  let(:account) { create(:account, limits: { 'emails' => 50 }) }
  let(:threads) { 25 }

  around do |example|
    # rubocop:disable Style/GlobalVars
    stand_in = $alfred
    server = Redis::Config.app
    $alfred = ConnectionPool.new(size: threads, timeout: 5) { Redis::Namespace.new('letters_at_once_spec', redis: Redis.new(server)) }
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: 'spec-provisioning-secret-0123456789abcdef-0123456789abcdef') { example.run }
  ensure
    $alfred.with { |redis| redis.scan_each(match: '*') { |key| redis.del(key) } }
    $alfred.shutdown(&:close)
    $alfred = stand_in
    # rubocop:enable Style/GlobalVars
  end

  # Each thread as a job of its own, with the account as it read it.
  # A block names the kind by the thread's number.
  def ask_at_once(count = 1, kind: 'invitations')
    accounts = Array.new(threads) { described_class.find(account.id) }
    at_once(accounts.map.with_index do |one, number|
      of_kind = block_given? ? yield(number) : kind
      -> { Array.new(5) { one.reserve_email_send_capacity(count, kind: of_kind) } }
    end).flatten.count(true)
  end

  # What each of these answers, in its order.
  def at_once(blocks)
    ready = Queue.new
    asking = blocks.map { |block| Thread.new { ready.pop && block.call } }
    threads.times { ready << :go }
    asking.map(&:value)
  end

  it 'keeps the last fifth of the day for answers, whatever else asks at the same moment' do
    expect([ask_at_once, account.emails_sent_today]).to eq([40, 40])

    expect([ask_at_once(1, kind: 'answers'), account.emails_sent_today]).to eq([10, 50])
  end

  it 'keeps the last fifth of the day from answers, however many go at the same moment' do
    expect([ask_at_once(1, kind: 'answers'), account.emails_sent_today]).to eq([40, 40])

    expect([ask_at_once(1, kind: 'transcripts'), account.emails_sent_today]).to eq([10, 50])
  end

  it 'gives neither more than its part and both together the whole number when they ask at the same moment' do
    let_go = ask_at_once { |number| number.even? ? 'answers' : 'invitations' }
    sent = Inclamo::AccountLetters::Kinds.today(account.id)

    expect([let_go, account.emails_sent_today, sent.values.sum]).to eq([50, 50, 50])
    expect(sent.values.max).to be <= 40
  end

  it 'lets the letters one network causes go to its five addresses, however many go at the same moment, and as many as there are to each' do
    # Two letters to each address but the last.
    emails = Array.new(threads) { |number| "v#{number / 2}@one.example" }
    chats = emails.map { |email| Conversation.new(account: account, contact: Contact.new(email: email)) }

    let_go = at_once(chats.map { |chat| -> { Inclamo::AccountLetters::OneNetwork.take(chat, 'a-network') } })

    expect(emails.zip(let_go).uniq.map(&:last).tally).to eq(true => 5, false => 8)
  end
end
