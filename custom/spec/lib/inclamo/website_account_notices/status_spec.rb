# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require Rails.root.join('custom/spec/support/website_account_notices')

# The operator's two commands about the website accounts and the store app: the
# numbers to compare with the app's own, what waits and why, and a stopped one
# started again.
RSpec.describe Inclamo::WebsiteAccountNotices::Status do
  include_context 'with the app told of website accounts'

  let(:start) { Time.utc(2026, 12, 29, 10) }

  before { travel_to(start) }
  after { travel_back }

  def task(name)
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    load Rails.root.join('custom/lib/tasks/inclamo_website_accounts.rake') unless Rake::Task.task_defined?("inclamo:website_accounts:#{name}")
    Rake::Task["inclamo:website_accounts:#{name}"].tap(&:reenable)
  end

  # What a command prints on the operator's screen.
  def printed(name, *)
    screen = StringIO.new
    before = $stdout
    $stdout = screen
    task(name).invoke(*)
    screen.string
  ensure
    $stdout = before
  end

  def expect_refused(reason, *)
    expect { task('retry').invoke(*) }.to raise_error(SystemExit).and output(reason).to_stderr
  end

  it 'prints what the app confirmed, what waits since when, and what stopped and why' do
    active = Array.new(3) { website_account }
    suspended = website_account(status: :suspended)
    stub_app
    run
    waiting, stopped = Array.new(2) { website_account }
    active.last.update!(status: :suspended)
    stub_app { |id, _| id == stopped.id ? refusal(409, 'account_has_merchant') : refusal(503, 'unavailable', retry_after: '600') }
    travel(1.hour)
    run

    expect(printed('status').lines(chomp: true)).to eq(
      ['Confirmed by the store app as active: 3',
       'Confirmed by the store app as suspended: 1',
       'Waiting: 2, the longest since 2026-12-29T11:00:00Z',
       # A suspension waits five minutes, though the app named ten.
       "  account #{active.last.id}: 1 attempt, unavailable, the next not before 2026-12-29T11:05:00Z",
       "  account #{waiting.id}: 1 attempt, unavailable, the next not before 2026-12-29T11:10:00Z",
       'Stopped: 1',
       "  account #{stopped.id}: account_has_merchant, since 2026-12-29T11:00:00Z"]
    )
    expect(notice_of(suspended).confirmed_state).to eq('suspended')
  end

  it 'names the accounts whose site\'s address the app does not have, and why' do
    refused, = Array.new(2) { website_account }
    unreadable = website_account(website_url: 'our new shop')
    stub_app { |id, body| confirmation(id, body['state'], site_url: id == refused.id ? 'refused' : 'taken') }
    run

    expect(printed('status')).to eq(<<~TEXT)
      Confirmed by the store app as active: 3
      Confirmed by the store app as suspended: 0
      Waiting: 0
      Stopped: 0
      Without the address of the site: 2
        account #{refused.id}: address_refused, since 2026-12-29T10:00:00Z
        account #{unreadable.id}: address_unreadable, since 2026-12-29T10:00:00Z
    TEXT
  end

  it 'says when an account is told next as it will be: a new state does not wait out the pause of another one' do
    stub_app { refusal(503, 'unavailable', retry_after: '86400') }
    named, unnamed = Array.new(2) { website_account }
    run
    notice_of(unnamed).update!(asked_to_wait_at: nil)
    [named, unnamed].each { |account| account.update!(status: :suspended) }
    travel(2.minutes)

    expect(printed('status')).to include("account #{named.id}: 1 attempt, unavailable, the next not before 2026-12-29T10:05:00Z",
                                         "account #{unnamed.id}: 1 attempt, unavailable, the next not before 2026-12-29T10:00:00Z")
  end

  it 'counts an erased account no more, and one the job has not seen yet as waiting' do
    stub_app
    gone = website_account
    run
    gone.destroy!
    2.times do
      travel(1.minute)
      run
    end
    website_account

    expect(printed('status')).to eq(<<~TEXT)
      Confirmed by the store app as active: 0
      Confirmed by the store app as suspended: 0
      Waiting: 1, the longest since 2026-12-29T10:02:00Z
      Stopped: 0
    TEXT
  end

  it 'names the settings that are missing, and never what they hold' do
    website_account

    with_modified_env(INCLAMO_APP_URL: 'http://not-https.example.test', INCLAMO_APP_PROVISIONING_SECRET: 'too-short-a-secret') do
      text = printed('status')
      expect(text).to include('The store app is told nothing: not set, or not as it has to be: INCLAMO_APP_URL, INCLAMO_APP_PROVISIONING_SECRET')
      expect(text).not_to match(/not-https|too-short/)
    end
    expect(printed('status')).not_to include('told nothing')
  end

  it 'starts a stopped one again, which the next run tells' do
    account = website_account
    answers = [refusal(409, 'account_mismatch')]
    stub_app { |id, body| answers.shift || confirmation(id, body['state']) }
    run
    travel(3.days)
    run
    expect(said.size).to eq(1)

    expect(printed('retry', account.id.to_s)).to eq("Account #{account.id} is told to the store app again, within a minute or two.\n")
    expect(notice_of(account)).to have_attributes(stopped_at: nil, attempts: 0, waiting_since: Time.current)
    run

    expect(said.size).to eq(2)
    expect(notice_of(account).confirmed_state).to eq('active')
  end

  it 'starts nothing else, and says why' do
    stub_app { refusal(401, 'unauthorized') }
    waiting = website_account
    other = create(:account)
    run

    expect_refused(/Not started again: account #{waiting.id} is not stopped: 1 attempt, unauthorized, the next not before 2026-12-29T11:00/,
                   waiting.id.to_s)
    expect_refused(/Not started again: the store app is told nothing of an account "#{other.id}"/, other.id.to_s)
    expect_refused(/Not started again: the store app is told nothing of an account "one"/, 'one')
    expect_refused(/Not started again: the store app is told nothing of an account ""/)
    expect(notice_of(waiting).next_attempt_at).to eq(1.hour.from_now)
  end
end
