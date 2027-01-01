# frozen_string_literal: true

require 'rails_helper'

# The state of a sign-in at a platform, from the press of the button to the
# return of the browser.
RSpec.describe Inclamo::Marketplaces::AuthorizationState do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:issued) { issue }

  def issue(**changes)
    described_class.issue(account: account, user: user, platform: 'olx', country: 'ua', **changes)
  end

  def take(state = issued.state, token = issued.browser_token, platform: 'olx')
    described_class.take(state, token, platform: platform)
  end

  it 'says what the sign-in was for, to the browser that started it' do
    connection = create(:inclamo_marketplace_connection, account: account)

    expect(take).to have_attributes(outcome: :valid, valid?: true, account_id: account.id, user_id: user.id, country: 'ua', connection_id: nil)
    again = issue(connection: connection)
    expect(take(again.state, again.browser_token)).to have_attributes(outcome: :valid, connection_id: connection.id)
  end

  it 'is good once' do
    take

    expect(take).to have_attributes(outcome: :expired, valid?: false, account_id: account.id)
  end

  it 'is given to one of two returns at the same moment' do
    issued
    other = nil
    # The second one comes and goes after the first has read the state.
    allow(Redis::Alfred).to receive(:get).and_wrap_original do |read, key|
      read.call(key).tap do
        next if other

        other = :on_its_way
        other = take.outcome
      end
    end

    expect([take.outcome, other]).to eq(%i[expired valid])
  end

  it 'is good for half an hour' do
    issued
    keys = Redis::Alfred.with { |redis| redis.keys('INCLAMO_MARKETPLACES_STATE::*') }

    expect(keys.map { |key| Redis::Alfred.ttl(key) }.max).to be_between(1700, 1800)
    keys.each { |key| Redis::Alfred.delete(key) }
    expect(take.outcome).to eq(:expired)
  end

  it 'is not good in another browser, and is used up there' do
    [nil, '', 'another-token', issue.browser_token].each do |token|
      one = issue

      expect(take(one.state, token)).to have_attributes(outcome: :expired, country: nil, connection_id: nil)
      expect(take(one.state, one.browser_token).outcome).to eq(:expired)
    end
  end

  it 'is not good on the way back from another platform' do
    expect(take(platform: 'prom').outcome).to eq(:expired)
  end

  it 'names nobody when it is not ours: forged, changed or none at all' do
    account_id, user_id, nonce, signature = issued.state.split('.')
    foreign = ["#{account_id}.#{user_id}.#{nonce}.#{'0' * 64}", "#{account.id + 1}.#{user_id}.#{nonce}.#{signature}",
               "#{account_id}.#{user_id.to_i + 1}.#{nonce}.#{signature}", "#{issued.state}\n", "x#{issued.state}", 'state', '', nil, ['x']]

    foreign.each { |state| expect(take(state)).to have_attributes(outcome: :invalid, account_id: nil, user_id: nil), state.inspect }
    expect(take.outcome).to eq(:valid)
  end

  it "is not TikTok Shop's, nor TikTok Shop's ours" do
    other = Inclamo::TiktokShop::ConnectState.issue(account: account, user: user)

    expect(take(other.state, other.browser_token).outcome).to eq(:invalid)
    expect(Inclamo::TiktokShop::ConnectState.take(issued.state, issued.browser_token).outcome).to eq(:invalid)
  end

  it 'keeps neither the state nor the cookie readable' do
    nonce = issued.state.split('.')[2]
    kept = Redis::Alfred.with { |redis| redis.keys('INCLAMO_MARKETPLACES_STATE::*').map { |key| [key, redis.get(key)] } }.flatten.join

    expect("#{kept} #{issued.inspect} #{issued}").not_to match(/#{nonce}|#{issued.browser_token}/)
  end
end
