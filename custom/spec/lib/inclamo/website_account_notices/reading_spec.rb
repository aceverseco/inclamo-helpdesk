# frozen_string_literal: true

require 'rails_helper'

# What each answer of the store app means (docs/app-website-account.md): what
# is told, how long to wait, when to stop, and what a person has to look at.
RSpec.describe Inclamo::WebsiteAccountNotices::Reading do
  # `wait` is the answer's Retry-After.
  def answer(status, wait: nil, **fields)
    fields = fields.transform_keys(&:to_s)
    Inclamo::Provisioning::AppRequest::Answer.new(status: status, fields: fields, code: fields['error'], retry_after: wait)
  end

  def success(status = 200, **fields)
    answer(status, contract: 2, account_id: 42, **fields)
  end

  def reading(answer, state: 'active')
    described_class.new(answer, account_id: 42, state: state)
  end

  # In one line: the code, whether to try at once, how long to wait, whether to
  # stop, whether a person has to know, and what is recorded.
  def summary(answer, state: 'active')
    of = reading(answer, state: state)
    [of.code, of.try_again?, of.wait, of.stopped?, of.alarm?, of.outcome]
  end

  describe 'a success' do
    it 'tells what was sent, when it names this account and that state' do
      { 'active' => %w[created existed restored], 'suspended' => %w[suspended] }.each do |state, outcomes|
        outcomes.each do |outcome|
          expect(summary(success(state: state, outcome: outcome), state: state)).to eq([nil, false, 0.seconds, false, false, "notice_#{state}"])
        end
      end
      expect(reading(success(201, state: 'active', outcome: 'created'))).to be_told
    end

    it 'tells a suspension or an erasure to an app that holds nothing of the account' do
      %w[suspended erased].product(%w[none erased]).each do |state, outcome|
        expect(summary(success(outcome: outcome), state: state)).to eq([nil, false, 0.seconds, false, false, "notice_#{state}"])
      end
    end

    it 'does not tell what it does not name' do
      {
        answer(200) => 'unreadable',
        answer(200, account_id: 42, state: 'active') => 'unreadable',
        answer(200, contract: 1, account_id: 42, state: 'active') => 'unreadable',
        answer(200, contract: 2, account_id: '42', state: 'active') => 'unreadable',
        answer(200, contract: 2, account_id: 42) => 'unreadable',
        answer(200, contract: 2, account_id: 43, state: 'active') => 'other_account',
        success(state: 'suspended') => 'other_state',
        # Nothing held of an account that is active is no confirmation.
        success(outcome: 'none') => 'other_state',
        success(outcome: 'erased') => 'other_state'
      }.each do |given, code|
        expect(summary(given)).to eq([code, true, 1.hour, false, true, "notice_invalid:#{code}"])
      end
      expect(summary(success(state: 'active'), state: 'erased').first).to eq('other_state')
      expect(summary(success(state: 'active', outcome: 'none'), state: 'suspended').first).to eq('other_state')
    end
  end

  it 'takes a redirect for no answer, and a person has to know' do
    expect(summary(answer(307))).to eq(['redirect', true, 1.hour, false, true, 'notice_invalid:redirect'])
  end

  it 'tries again at once and then in an hour after no answer, or a server error that names no time, and leaves the operator alone' do
    expect(summary(nil)).to eq(['no_answer', true, 1.hour, false, false, 'notice_no_answer'])
    expect(summary(answer(500))).to eq(['http_500', true, 1.hour, false, false, 'notice_refused:http_500'])
    expect(summary(answer(503, error: 'unavailable'))).to eq(['unavailable', true, 1.hour, false, false, 'notice_refused:unavailable'])
  end

  it 'waits as long as the app names, a day at most' do
    expect(summary(answer(503, error: 'unavailable', wait: 60))).to eq(['unavailable', false, 60.seconds, false, false, 'notice_refused:unavailable'])
    expect(summary(answer(429, error: 'rate_limited', wait: 900))).to eq(['rate_limited', false, 15.minutes, false, false, 'notice_refused:rate_limited'])
    expect(summary(answer(503, error: 'unavailable', wait: 7 * 86_400))[2]).to eq(1.day)
    expect(summary(answer(403, error: 'website_accounts_off', wait: 7200))[2]).to eq(2.hours)
  end

  it 'waits an hour after a 429 that names no time, and a person has to know' do
    expect(summary(answer(429, error: 'rate_limited'))).to eq(['rate_limited', false, 1.hour, false, true, 'notice_refused:rate_limited'])
  end

  it 'sends a copy the app took already again with the next run' do
    expect(summary(answer(409, error: 'request_id_reused')))
      .to eq(['request_id_reused', false, 0.seconds, false, false, 'notice_refused:request_id_reused'])
  end

  it 'has the suspension said first when the app holds an erased account as active' do
    held = answer(409, error: 'account_active')

    expect(summary(held, state: 'erased')).to eq(['account_active', false, 0.seconds, false, true, 'notice_refused:account_active'])
    expect(reading(held, state: 'erased')).to be_suspend_first
    # To anything else it is an answer nobody expects.
    expect(summary(held)).to eq(['account_active', false, 1.hour, false, true, 'notice_refused:account_active'])
    expect(reading(held)).not_to be_suspend_first
  end

  it 'stops at what a repeat does not cure' do
    %w[account_has_merchant account_mismatch account_erased].each do |code|
      expect(summary(answer(409, error: code))).to eq([code, false, 1.hour, true, true, "notice_refused:#{code}"])
    end
    expect(reading(answer(422, error: 'account_erased'))).not_to be_stopped
  end

  it 'waits an hour after any other refusal, and a person has to know' do
    {
      answer(401, error: 'unauthorized') => 'unauthorized',
      answer(403, error: 'installation_mismatch') => 'installation_mismatch',
      answer(403, error: 'website_accounts_off') => 'website_accounts_off',
      answer(403) => 'http_403',
      answer(404) => 'http_404',
      answer(404, error: 'not_found') => 'not_found',
      answer(405, error: 'method_not_allowed') => 'method_not_allowed',
      answer(409, error: 'something_new') => 'something_new',
      answer(413, error: 'invalid_request') => 'invalid_request',
      answer(422, error: 'contract_unsupported') => 'contract_unsupported',
      answer(418) => 'http_418'
    }.each do |given, code|
      expect(summary(given)).to eq([code, false, 1.hour, false, true, "notice_refused:#{code}"])
    end
  end

  it 'reads the limit of users where there is one, and says when it does not read' do
    limits = [5, 1, 1000, nil].map { |limit| reading(success(state: 'active', userLimit: limit)) }
    expect(limits).to all(be_user_limit.and(be_user_limit_reads))
    expect(limits.map(&:user_limit)).to eq([5, 1, 1000, nil])

    [0, 1001, -1, '5', 5.5, [5]].each do |limit|
      expect(reading(success(state: 'active', userLimit: limit))).to be_user_limit.and(have_attributes(user_limit_reads?: false))
    end
    expect(reading(success(state: 'active'))).not_to be_user_limit
    # Not of an answer that tells nothing.
    expect(reading(success(state: 'suspended', userLimit: 9))).not_to be_user_limit
    expect(reading(nil)).not_to be_user_limit
  end

  describe 'the fields it was sent' do
    let(:sent) { [:site_url, :language, :move_site, :articles] }
    let(:words) { { site_url: 'taken', articles: 'taken', move_site: 'none' } }

    def read?(**said)
      reading(success(state: 'active', **words, **said)).read?(sent)
    end

    it 'are read when the app has a word for each, the language aside' do
      { site_url: %w[taken none refused], articles: %w[taken refused], move_site: %w[taken none] }.each do |field, known|
        known.each { |word| expect(read?(field => word)).to be(true) }
        expect([read?(field => 'something else'), read?(field => nil)]).to eq([false, false])
      end
      expect(read?(articles: 'none')).to be(false)
    end

    it 'are only those, and none of an app that holds nothing' do
      expect(reading(success(state: 'active', site_url: 'taken')).read?([:site_url])).to be(true)
      expect(reading(success(state: 'active')).read?([])).to be(true)
      expect(reading(success(outcome: 'none'), state: 'suspended').read?([:site_url])).to be(true)
    end

    it 'may be refused, in an answer that tells' do
      refused = success(state: 'active', site_url: 'refused', articles: 'taken')
      expect([reading(refused).refused?(:site_url), reading(refused).refused?(:articles)]).to eq([true, false])
      expect(reading(refused, state: 'suspended').refused?(:site_url)).to be(false)
    end
  end

  describe 'the AI agent and the month' do
    let(:month) { { tickets: { used: 12, of: 50 }, voice_minutes: { used: 7, of: 30 } } }

    def said(**fields)
      reading(success(state: 'active', **fields.deep_stringify_keys.symbolize_keys))
    end

    it 'are read as the app says them, each by itself' do
      until_then = Time.utc(2027, 2, 1)
      of = said(agent: { state: 'paused', until: '2027-02-01T02:00:00+02:00' }, allowance: { **month, until: '2027-02-01T00:00:00Z' })
      expect([of.agent, of.allowance]).to eq([{ state: 'paused', until: until_then, paused_by: nil }, month])

      %w[off starting answers].each do |state|
        expect(said(agent: { state: state, until: nil, paused_by: 'account' }).agent).to eq(state: state, until: nil, paused_by: nil)
      end
      expect(said(agent: { state: 'answers' }).allowance).to be_nil
      expect(said(allowance: month).agent).to be_nil
    end

    it 'count the replies of the AI too, where the app says them in numbers' do
      replies = { used: 64, of: 800 }
      expect(said(allowance: { **month, replies: replies }).allowance).to eq({ **month, replies: replies })
      [nil, 64, { used: 64 }, { used: '64', of: 800 }, { used: -1, of: 800 }].each do |unread|
        expect(said(allowance: { **month, replies: unread }).allowance).to eq(month), unread.inspect
      end
      expect(said(allowance: { replies: replies }).allowance).to be_nil
    end

    it 'tell whose limit a pause comes from, and a pause that names none or an unknown one is read all the same' do
      { 'account' => 'account', 'replies' => 'replies', 'everyone' => 'everyone', 'somebody' => nil, nil => nil, 7 => nil, ['account'] => nil }.each do |limit, read|
        pause = said(agent: { state: 'paused', until: '2027-02-01T00:00:00Z', paused_by: limit })
        expect(pause.agent).to eq(state: 'paused', until: Time.utc(2027, 2, 1), paused_by: read), limit.inspect
      end
      expect(said(agent: { state: 'paused', until: nil, paused_by: 'account' }).agent).to be_nil
    end

    it 'are none where the app does not say them, or not in words of the contract' do
      [{}, { agent: nil, allowance: nil }, { agent: 'answers', allowance: 12 }, { agent: { state: 'on' }, allowance: { tickets: month[:tickets] } },
       { agent: { state: 'paused', until: 'soon' }, allowance: { **month, voice_minutes: { used: '7', of: 30 } } }].each do |fields|
        expect([said(**fields).agent, said(**fields).allowance]).to eq([nil, nil]), fields.inspect
      end
      refused = reading(answer(503, agent: { 'state' => 'answers' }))
      expect(refused.agent).to be_nil
    end
  end
end
