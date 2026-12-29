# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require Rails.root.join('custom/spec/support/website_account_notices')

# The operator's command for a database that came back from a backup: what the
# app confirmed since is not in it, and the accounts made since have numbers
# the app holds and the helpdesk would give again.
RSpec.describe 'inclamo:website_accounts:after_restore' do # rubocop:disable RSpec/DescribeClass
  include_context 'with the app told of website accounts'

  let(:start) { Time.utc(2026, 12, 29, 10) }

  let(:sequence) { "pg_get_serial_sequence('accounts', 'id')" }

  before { travel_to(start) }

  # A sequence is not put back with the example's transaction.
  around do |example|
    connection = ActiveRecord::Base.connection
    last = connection.select_value("SELECT nextval(#{sequence})")
    example.run
    connection.execute("SELECT setval(#{sequence}, #{last} + 100)")
  end

  after { travel_back }

  def run_later(length = 1.minute)
    travel(length)
    run
  end

  # What the command prints on the operator's screen.
  def after_restore
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    name = 'inclamo:website_accounts:after_restore'
    load Rails.root.join('custom/lib/tasks/inclamo_website_accounts.rake') unless Rake::Task.task_defined?(name)
    screen = StringIO.new
    before = $stdout
    $stdout = screen
    Rake::Task[name].tap(&:reenable).invoke
    screen.string
  ensure
    $stdout = before
  end

  # The rows of the account and its notice as they are now, brought back by a
  # restore later on.
  def backup_of(account)
    rows = [account.reload, notice_of(account)].map { |row| [row, row.attributes] }
    -> { rows.each { |row, attributes| row.class.find(row.id).update_columns(attributes.except('id')) } } # rubocop:disable Rails/SkipsModelValidations
  end

  def next_account_id
    ActiveRecord::Base.connection.select_value("SELECT nextval(#{sequence})")
  end

  it 'has the app told again of accounts it holds in another state than the backup says' do
    stub_app
    suspended_since, restored_since, same = Array.new(3) { website_account }
    restored_since.update!(status: :suspended)
    run
    restore = [suspended_since, restored_since, same].map { |account| backup_of(account) }
    suspended_since.update!(status: :suspended)
    restored_since.update!(status: :active)
    run_later
    restore.each(&:call)
    said.clear

    3.times { run_later(1.day) }
    expect(said).to be_empty

    expect(after_restore).to include('3 website accounts are told to the store app again')
    run_later
    expect(said.map { |id, body| [id, body['state'], body['site_url']] })
      .to contain_exactly([suspended_since.id, 'active', 'https://site.example'], [restored_since.id, 'suspended', 'https://site.example'],
                          [same.id, 'active', 'https://site.example'])

    3.times { run_later }
    expect(said.size).to eq(3)
  end

  it 'starts again what was stopped or waits for a day, with a request id of its own' do
    stub_app { |id, _| id.even? ? refusal(409, 'account_mismatch') : refusal(503, 'unavailable', retry_after: '86400') }
    accounts = Array.new(2) { website_account }
    run
    before = request_ids

    after_restore
    expect(accounts.map { |account| notice_of(account) })
      .to all(have_attributes(stopped_at: nil, asked_to_wait_at: nil, sending_state: nil, attempts: 0, last_code: nil))
    stub_app
    run_later

    expect(said.last(2).map(&:first)).to match_array(accounts.map(&:id))
    expect(request_ids.uniq.size).to eq(4)
    expect(request_ids.first(2)).to eq(before)
    expect(accounts.map { |account| notice_of(account).confirmed_state }).to eq(%w[active active])
  end

  it 'has the suspension of an account that is gone said before its erasure, whatever the backup says was confirmed' do
    stub_app
    account = website_account(status: :suspended)
    run
    account.destroy!
    after_restore
    said.clear

    3.times { run_later }

    expect(states_said).to eq(%w[suspended erased])
  end

  it 'gives no new account a number the app may hold, and says from which number on they are' do
    account = website_account
    last = next_account_id

    above = after_restore[/New accounts have numbers above (\d+)/, 1].to_i

    expect(above).to be >= last + 1_000_000
    expect(website_account.id).to be > above
    expect(Account.find(account.id)).to eq(account)
  end

  it 'moves the numbers on by as much again when it is run again, and tells nothing twice at once' do
    stub_app
    website_account
    first = after_restore[/above (\d+)/, 1].to_i
    second = after_restore[/above (\d+)/, 1].to_i
    run
    run_later

    expect(second).to be >= first + 1_000_000
    expect(said.size).to eq(1)
  end
end
