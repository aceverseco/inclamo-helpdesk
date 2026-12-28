# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

# The access of a platform with a sign-in, renewed while it is used. Every
# token and number is made up.
RSpec.describe Inclamo::Marketplaces::FreshToken do
  include_context 'with the test marketplace'

  let(:errors) { Inclamo::Marketplaces::Error }
  let(:ends) { 15.minutes.from_now }
  let(:connection) { connected }

  before do
    test_market.signs_in = true
    test_market.shops = { 'access-1' => '101', 'access-2' => '101', 'access-3' => '101' }
  end

  def connected(**changes)
    create(:inclamo_marketplace_connection, :signed_in, platform: 'test', external_account_id: '101', credential_expires_at: ends,
                                                        credentials: { 'access_token' => 'access-1', 'refresh_token' => 'refresh-1' }, **changes)
  end

  # One reading call; what it was called with and what came of it.
  def call(record = connection, purpose: :poll)
    Inclamo::Marketplaces.with_fresh_token(record, purpose: purpose) { |adapter| adapter.check.external_account_id }
  end

  def failure(record = connection)
    call(record)
    nil
  rescue errors => e
    expect("#{e.message} #{e.inspect} #{e.cause.inspect}").not_to match(/access-\d|refresh-\d/)
    e
  end

  def asked
    test_market.calls.map { |kind, *rest| [kind, rest.last] }
  end

  # The row as it is stored, whatever the object in memory holds.
  def row(record = connection)
    Inclamo::MarketplaceConnection.find(record.id)
  end

  def unauthorized
    errors::Unauthorized.new('test answered 401')
  end

  describe 'an access that is good' do
    it 'is used as it is' do
      expect(call).to eq('101')
      expect(test_market.calls).to eq([[:check, :poll, 'access-1']])
    end

    it 'is used until the platform refuses it where nobody knows its end' do
      connection.update!(credential_expires_at: nil)

      expect(call).to eq('101')
      expect(asked).to eq([[:check, 'access-1']])
    end
  end

  describe 'an access that has ended' do
    it 'is renewed before the call, and what came is kept' do
      freeze_time
      connection.update!(credential_expires_at: 1.second.ago)
      test_market.renewals = [test_tokens('access-2', 'refresh-2', ends: 20.minutes.from_now, renewal_ends: 29.days.from_now)]

      expect(call).to eq('101')

      expect(asked).to eq([[:renew, 'refresh-1'], [:check, 'access-2']])
      expect(row).to have_attributes(status: 'connected', credentials: { 'access_token' => 'access-2', 'refresh_token' => 'refresh-2' },
                                     credential_expires_at: 20.minutes.from_now, renewal_expires_at: 29.days.from_now,
                                     credential_digest: connection.credential_digest, external_account_id: '101')
    end

    it 'is one that ends within the margin the platform names' do
      test_market.renewals = [test_tokens('access-2')]
      connection.update!(credential_expires_at: 119.seconds.from_now)
      allow(test_market).to receive(:renew_ahead).and_return(0)
      call
      expect(asked).to eq([[:check, 'access-1']])

      allow(test_market).to receive(:renew_ahead).and_return(120)
      call
      expect(asked.last(2)).to eq([[:renew, 'refresh-1'], [:check, 'access-2']])
    end

    it 'is replaced for the next caller too, who may hold the connection as it was' do
      connection.update!(credential_expires_at: 1.second.ago)
      stale = row
      test_market.renewals = [test_tokens('access-2')]

      expect([call, call(stale)]).to eq(%w[101 101])
      expect(asked).to eq([[:renew, 'refresh-1'], [:check, 'access-2'], [:check, 'access-2']])
    end
  end

  describe 'an access the platform refuses before its end' do
    before { test_market.shops = { 'access-2' => '101' } }

    it 'is renewed, and the call is made once more, a reply too' do
      test_market.renewals = [test_tokens('access-2')]

      expect(call(purpose: :reply)).to eq('101')
      expect(test_market.calls).to eq([[:check, :reply, 'access-1'], [:renew, 'refresh-1'], [:check, :reply, 'access-2']])
      expect(row).to be_connected
    end

    it 'has not to be renewed again by a caller who was refused with the one before' do
      stale = row
      test_market.renewals = [test_tokens('access-2')]
      call

      expect(call(stale)).to eq('101')
      expect(asked.count { |kind, _| kind == :renew }).to eq(1)
    end

    it 'stops the connection when the platform gives the same one back and refuses it again' do
      test_market.renewals = [test_tokens('access-1', ends: 3.minutes.from_now)]

      expect(failure).to be_an_instance_of(errors::Unauthorized)

      expect(asked).to eq([[:check, 'access-1'], [:renew, 'refresh-1'], [:check, 'access-1']])
      expect(row).to have_attributes(status: 'refused', problem: 'key_refused', problem_at: be_within(5.seconds).of(Time.current))
    end

    it 'says nothing against the seller when another call has renewed it meanwhile' do
      test_market.renewals = [test_tokens('access-9')]
      calls = 0

      expect do
        Inclamo::Marketplaces.with_fresh_token(connection, purpose: :poll) do
          calls += 1
          row.update!(credentials: { 'access_token' => 'access-2', 'refresh_token' => 'refresh-3' }) if calls == 2
          raise unauthorized
        end
      end.to raise_error(errors::Unreachable)
      expect(calls).to eq(2)
      expect(row).to have_attributes(status: 'connected', credentials: include('access_token' => 'access-2'))
    end
  end

  describe 'a renewal that fails' do
    before { connection.update!(credential_expires_at: 1.second.ago) }

    it 'stops the connection when the platform does not renew the access any more, and asks nothing after that' do
      stale = row
      test_market.renewals = [unauthorized]

      expect(failure).to be_an_instance_of(errors::Unauthorized)
      expect(row).to have_attributes(status: 'refused', problem: 'key_refused', external_account_id: '101')
      expect([failure, failure(stale), failure(row)]).to all(be_an_instance_of(errors::Unauthorized))
      expect(asked).to eq([[:renew, 'refresh-1']])
    end

    it "leaves the seller connected when the installation's application is refused" do
      before = row.attributes
      2.times do
        test_market.renewals = [errors::Forbidden.new('test does not take the application', problem: :application_refused)]
        expect(failure).to be_an_instance_of(errors::Forbidden).and(have_attributes(problem: :application_refused))
      end

      expect(row.attributes).to eq(before)
    end

    it 'leaves everything as it is when the platform is busy or shuts us out' do
      before = row.attributes
      [errors::Throttled, errors::EgressBlocked].each do |kind|
        test_market.renewals = [kind.new('test answered 429', retry_after: 30)]

        expect(failure).to be_an_instance_of(kind).and(have_attributes(retry_after: 30))
      end
      expect(row.attributes).to eq(before)
    end

    it 'without an answer leaves no doubt about the call: it was never made' do
      before = row.attributes
      [errors::Timeout, errors::Unavailable, errors::InvalidResponse, errors::Unreachable].each do |kind|
        test_market.renewals = [kind.new('test did not answer')]

        expect(failure).to be_an_instance_of(errors::Unreachable).and(have_attributes(outcome_unknown?: false)), kind.name
      end
      expect(row.attributes).to eq(before)
      expect(asked.map(&:first).uniq).to eq([:renew])
    end
  end

  describe 'what a renewal brought' do
    before { connection.update!(credential_expires_at: 1.second.ago) }

    it 'is kept when the call that needed it fails' do
      { errors::Timeout => 'refresh-2', errors::Refused => 'refresh-3', RuntimeError => 'refresh-4' }.each do |kind, refresh|
        test_market.renewals = [test_tokens('access-2', refresh, ends: 1.second.ago)]

        expect { Inclamo::Marketplaces.with_fresh_token(connection, purpose: :poll) { raise kind, 'the call failed' } }.to raise_error(kind)
        expect(row.credentials).to include('refresh_token' => refresh)
      end
      expect(row).to be_connected
    end

    it 'is not asked for inside a transaction, which could take it back' do
      expect { ActiveRecord::Base.transaction { call } }.to raise_error(/inside a transaction/)
      expect(test_market.calls).to be_empty
    end
  end

  it 'goes on failing as the call does, without a renewal, for any other error' do
    test_market.failure = errors::Forbidden.new('test answered 403')

    expect(failure).to be_an_instance_of(errors::Forbidden)
    expect(asked).to eq([[:check, 'access-1']])
    expect(row).to be_connected
  end

  it 'has nothing for a connection that was disconnected or went with its inbox, also while the platform was asked' do
    test_market.shops = {}
    gone = connected(external_account_id: '102')
    [connection, gone].each do |record|
      record.update!(credential_expires_at: nil)
      expect do
        Inclamo::Marketplaces.with_fresh_token(record, purpose: :poll) do
          record == gone ? row(record).destroy! : row(record).disconnect!
          raise unauthorized
        end
      end.to raise_error(errors::Unauthorized)
    end

    expect(row).to have_attributes(status: 'disconnected', problem: nil, credentials: nil)
    expect(failure(row)).to be_an_instance_of(errors::Unauthorized)
    expect(asked).to be_empty
  end

  it 'renews nothing for a platform with a key, and leaves its refusals to the caller' do
    test_market.signs_in = false
    keyed = create(:inclamo_marketplace_connection, platform: 'test', credentials: { 'token' => 'key-a' }, credential_expires_at: 1.day.ago)
    test_market.shops = { 'key-a' => '101' }

    expect(call(keyed)).to eq('101')
    test_market.shops = {}
    expect(failure(keyed)).to be_an_instance_of(errors::Unauthorized)

    expect(test_market.calls).to eq([[:check, :poll, 'key-a']] * 2)
    expect(row(keyed)).to be_connected
    ActiveRecord::Base.transaction { expect(failure(keyed)).to be_an_instance_of(errors::Unauthorized) }
  end

  it 'writes no token to the log' do
    lines = StringIO.new
    allow(Rails).to receive(:logger).and_return(ActiveSupport::Logger.new(lines, level: :debug))
    allow(ActiveRecord::Base).to receive(:logger).and_return(ActiveSupport::Logger.new(lines, level: :debug))
    connection.update!(credential_expires_at: 1.second.ago)
    test_market.renewals = [test_tokens('access-2', 'refresh-2'), unauthorized]

    call
    test_market.shops = {}
    failure

    expect(lines.string).to include('UPDATE "inclamo_marketplace_connections"')
    expect(lines.string).not_to match(/access-\d|refresh-\d/)
  end
end
