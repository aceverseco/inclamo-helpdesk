# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/website_account_notices')

# The question to the store app about an account's AI agent, which the page of the
# agent asks (docs/app-website-account.md, section 10, part 1).
RSpec.describe Inclamo::WebsiteAccountNotices::Question do
  subject(:question) { described_class.new(account) }

  include_context 'with the app told of website accounts'

  let(:start) { Time.utc(2027, 1, 15, 10) }
  let(:account) { website_account }
  let(:about) do
    { agent: { state: 'paused', until: '2027-02-01T00:00:00Z', paused_by: 'everyone' },
      allowance: { tickets: { used: 50, of: 50 }, voice_minutes: { used: 7, of: 30 }, until: '2027-02-01T00:00:00Z' } }
  end
  let(:read) do
    { agent: { state: 'paused', until: '2027-02-01T00:00:00.000Z', paused_by: 'everyone' },
      allowance: { tickets: { used: 50, of: 50 }, voice_minutes: { used: 7, of: 30 } } }
  end

  before do
    travel_to(start)
    forget
  end

  after do
    travel_back
    forget
  end

  def forget
    Redis::Alfred.with { |redis| redis.scan_each(match: 'inclamo:website_agent:*') { |key| redis.del(key) } }
  end

  # The app confirms the account as active; what it is asked after that is in `said`.
  def confirmed(**with)
    stub_app { |id, body| confirmation(id, body['state'], **with) }
    account
    run
    said.clear
  end

  it 'has the four required fields alone, and brings what the app says of its side and of the month' do
    confirmed(**about)

    expect(question.answer).to eq(read)

    expect(said.sole.second).to eq('contract' => 2, 'helpdesk_url' => ProvisioningRequests::HELPDESK_URL, 'state' => 'active',
                                   'created_at' => '2027-01-15T10:00:00Z')
  end

  it 'is not asked twice in a minute, and then again' do
    confirmed(**about)

    2.times { expect(described_class.new(account).answer).to eq(read) }
    expect(question.kept).to eq(read)
    expect(said.size).to eq(1)

    travel_for_redis
    expect(question.kept).to be_nil
    question.answer
    expect(said.size).to eq(2)
  end

  # Redis has a clock of its own.
  def travel_for_redis
    expect(Redis::Alfred.with { |redis| redis.ttl("inclamo:website_agent:#{account.id}:answer") }).to be_between(1, 60)
    Redis::Alfred.delete("inclamo:website_agent:#{account.id}:answer")
  end

  it 'waits five seconds for an app that is slow, asks one that is down once, and keeps that for the minute too' do
    confirmed
    allow(Inclamo::Provisioning::AppRequest).to receive(:new).and_call_original

    [Timeout::Error.new, Errno::ECONNREFUSED.new, refusal(503)].each do |failure|
      said.clear
      stub_app { failure }

      2.times { expect(question.answer).to eq({}) }

      expect(said.size).to eq(1)
      travel_for_redis
    end
    expect(Inclamo::Provisioning::AppRequest).to have_received(:new).with(hash_including(time_limit: 5)).exactly(3).times
  end

  it 'leaves the notice as it was, also when nothing is answered' do
    confirmed
    create(:article, account: account, portal: create(:portal, account: account))
    Inclamo::WebsiteAccountNotice.mark_waiting
    before = notice_of(account).attributes
    expect(before['waiting_since']).to be_present

    # When it was written to last is when something was met (Alarms, Status).
    travel(1.day)
    question.answer
    expect(notice_of(account).attributes).to eq(before)
    travel_for_redis
    stub_app { Timeout::Error.new }
    question.answer

    expect(notice_of(account).attributes).to eq(before)
  end

  it 'ends the wait for an app that was away, once that answers, and no wait the app named' do
    confirmed
    later = { sending_state: 'active', request_id: SecureRandom.uuid, attempts: 21, next_attempt_at: 1.hour.from_now }
    next_after = lambda do |asked_to_wait_at|
      notice_of(account).update!(**later, asked_to_wait_at: asked_to_wait_at)
      question.answer
      travel_for_redis
      notice_of(account).next_attempt_at
    end

    expect(next_after.call(start)).to eq(start + 1.hour)
    expect(next_after.call(nil)).to eq(start)
    stub_app { Timeout::Error.new }
    expect(next_after.call(nil)).to eq(start + 1.hour)
  end

  it 'holds the notice meanwhile, so that nothing else is said of the account at the same time' do
    confirmed
    create(:article, account: account, portal: create(:portal, account: account))
    meanwhile = nil
    stub_app do |id, body|
      meanwhile ||= [Inclamo::WebsiteAccountNotice.hold(notice_of(account).id), described_class.new(account).answer]
      confirmation(id, body['state'], **about)
    end

    expect(question.answer).to eq(read)
    expect([meanwhile, said.size]).to eq([[nil, {}], 1])
    run
    expect(said.size).to eq(2)
  end

  describe 'an account the app is not sure to hold as active' do
    before { confirmed(**about) }

    it 'is not asked about before the app has confirmed it' do
      notice_of(account).destroy!
      expect(question.answer).to eq({})

      Inclamo::WebsiteAccountNotice.make_missing
      expect(question.answer).to eq({})
    end

    it 'is not asked about after a suspension, also one that was not answered, nor after a stop' do
      as_it_was = notice_of(account).attributes
      [{ confirmed_state: 'suspended' }, { sending_state: 'suspended', request_id: SecureRandom.uuid },
       { stopped_at: Time.current }, { held_until: 1.minute.from_now }].each do |change|
        notice_of(account).update!(change)
        expect(question.answer).to eq({}), change.inspect
        notice_of(account).update!(as_it_was)
      end
      expect(said).to be_empty
      expect(question.answer).to eq(read)
    end

    it 'is asked about while the same is to be said again: the app was away, and the next try is an hour off' do
      notice_of(account).update!(sending_state: 'active', request_id: SecureRandom.uuid, attempts: 3, next_attempt_at: 1.hour.from_now)

      expect(question.answer).to eq(read)
      expect(notice_of(account)).to have_attributes(sending_state: 'active', attempts: 3, held_until: nil)
    end

    it 'is not asked about without the app\'s address or the secret' do
      [{ INCLAMO_APP_URL: nil }, { INCLAMO_APP_PROVISIONING_SECRET: nil }].each do |missing|
        with_modified_env(**missing) { expect(question.answer).to eq({}) }
      end
      expect(said).to be_empty
    end
  end

  it 'takes an answer that is not of this account or state for none' do
    confirmed
    stub_app { |id, _| confirmation(id + 1, 'active', **about) }
    expect(question.answer).to eq({})
  end

  describe 'with the wish to connect the agent again' do
    it 'says so, whatever was asked within the minute, and remembers when' do
      confirmed(**about)
      question.answer
      said.clear

      question.connect_again

      expect(said.sole.second).to eq('contract' => 2, 'helpdesk_url' => ProvisioningRequests::HELPDESK_URL, 'state' => 'active',
                                     'created_at' => '2027-01-15T10:00:00Z', 'connect_agent' => true)
      expect(question.connect_asked_at).to eq(start)
      expect(Redis::Alfred.with { |redis| redis.ttl("inclamo:website_agent:#{account.id}:connect_again") }).to be_between(1, 600)
    end

    it 'fails when the app cannot be asked or does not answer, and remembers nothing' do
      expect { question.connect_again }.to raise_error(Inclamo::Ai::Error::Busy)
      confirmed
      stub_app { refusal(429, 'rate_limited', Retry_After: 60) }
      expect { question.connect_again }.to raise_error(Inclamo::Ai::Error::NotAnswered)
      expect(question.connect_asked_at).to be_nil
    end
  end

  it 'leaves a line with the account\'s number, and no event' do
    confirmed
    allow(Rails.logger).to receive(:info)

    expect { question.answer }.not_to change(Inclamo::ProvisioningEvent, :count)

    line = /\A\[inclamo website accounts\] account #{account.id}, a question: answered \(status 200, \d+ ms\)\z/
    expect(Rails.logger).to have_received(:info).with(line)
  end
end
