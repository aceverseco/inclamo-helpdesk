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
  def ask_at_once(...)
    accounts = Array.new(threads) { described_class.find(account.id) }
    ready = Queue.new
    asking = accounts.map { |one| Thread.new { ready.pop && Array.new(3) { one.reserve_email_send_capacity(...) } } }
    threads.times { ready << :go }
    asking.flat_map(&:value).count(true)
  end

  it 'keeps the last fifth of the day for answers, whatever else asks at the same moment' do
    expect([ask_at_once, account.emails_sent_today]).to eq([40, 40])

    expect([ask_at_once(1, kind: 'answers'), account.emails_sent_today]).to eq([10, 50])
  end
end
