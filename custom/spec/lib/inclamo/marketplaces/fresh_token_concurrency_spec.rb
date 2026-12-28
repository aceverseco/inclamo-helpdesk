# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

# Several callers at once with an access that has ended, each with a database
# connection of its own. The first is held still while the platform renews.
RSpec.describe Inclamo::Marketplaces::FreshToken do
  self.use_transactional_tests = false

  include_context 'with the test marketplace'

  let!(:account) { create(:account) }
  let!(:connection) do
    create(:inclamo_marketplace_connection, :signed_in, platform: 'test', account: account, credential_expires_at: 1.minute.ago,
                                                        credentials: { 'access_token' => 'access-1', 'refresh_token' => 'refresh-1' })
  end

  before do
    test_market.signs_in = true
    test_market.shops = { 'access-2' => '101' }
  end

  after do
    Inclamo::MarketplaceConnection.where(account_id: account.id).delete_all
    remove_account(account)
  end

  def call
    record = Inclamo::MarketplaceConnection.find(connection.id)
    Inclamo::Marketplaces.with_fresh_token(record, purpose: :poll) { |adapter| adapter.check.external_account_id }
  rescue Inclamo::Marketplaces::Error => e
    e.class.name.demodulize
  end

  def renewals
    test_market.calls.count { |kind, _| kind == :renew }
  end

  # The platform's renewals, seen where they are made.
  def platform_renewals(*results)
    held = Object.new
    held.define_singleton_method(:next) { results.shift || raise('no renewal is left') }
    allow_any_instance_of(test_market).to receive(:renew) do # rubocop:disable RSpec/AnyInstance
      test_market.calls << [:renew]
      held.next.then { |one| one.is_a?(StandardError) ? raise(one) : one }
    end
    held
  end

  it 'renews once: the second caller waits and goes on with what the first one got' do
    platform = platform_renewals(test_tokens('access-2', 'refresh-2'))

    waited, *came = one_held(platform, :next, -> { call }, -> { call })

    expect(waited).to be(true)
    expect(came).to eq(%w[101 101])
    expect(renewals).to eq(1)
    expect(connection.reload.credentials).to eq('access_token' => 'access-2', 'refresh_token' => 'refresh-2')
  end

  it 'asks once also when the access is over, and stops the connection for both' do
    platform = platform_renewals(Inclamo::Marketplaces::Error::Unauthorized.new('test answered 401'))

    _, *came = one_held(platform, :next, -> { call }, -> { call })

    expect(came).to eq(%w[Unauthorized Unauthorized])
    expect(renewals).to eq(1)
    expect(connection.reload).to be_refused
  end

  it 'holds the row for the renewal only, not for the call after it' do
    platform_renewals(test_tokens('access-2', 'refresh-2'))
    locked = nil

    Inclamo::Marketplaces.with_fresh_token(connection, purpose: :poll) do
      locked = apart do
        Inclamo::MarketplaceConnection.transaction { Inclamo::MarketplaceConnection.lock('FOR UPDATE NOWAIT').find(connection.id) && false }
      rescue ActiveRecord::LockWaitTimeout
        true
      end.value
    end

    expect(locked).to be(false)
  end

  it 'does not wait for ever: the call was not made then' do
    platform = platform_renewals(test_tokens('access-2', 'refresh-2'))
    impatient = lambda do
      database = ActiveRecord::Base.connection
      usual = database.select_value('SHOW statement_timeout')
      database.execute("SET statement_timeout = '200ms'")
      call
    ensure
      database.execute("SET statement_timeout = '#{usual}'")
    end

    _, *came = one_held(platform, :next, -> { call }, impatient)

    expect(came).to eq(%w[101 Unreachable])
  end
end
