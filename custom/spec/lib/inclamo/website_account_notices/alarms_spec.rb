# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/website_account_notices')

# What the operator's chat is told about the website accounts the store app
# does not know as they are: once a day for one reason, with the number of
# accounts, and never with a secret or anything of a person's.
RSpec.describe Inclamo::WebsiteAccountNotices::Alarms do
  include_context 'with the app told of website accounts'

  let(:start) { Time.utc(2026, 12, 29, 10) }

  before { travel_to(start) }
  after { travel_back }

  def run_later(length = 1.minute)
    travel(length)
    run
  end

  it 'names the reason and the number of the accounts in one line' do
    stub_app { refusal(401, 'unauthorized') }
    accounts = Array.new(3) { website_account }

    run

    expect(lines).to eq(["The store app was not told of 3 website accounts (#{accounts.map(&:id).join(', ')}): it refuses the signature. " \
                         'INCLAMO_APP_PROVISIONING_SECRET differs on the two sides, or a clock is wrong. ' \
                         'Installation: https://helpdesk.example.test.'])
    expect(accounts.map(&:reload)).to all(be_active)
  end

  it 'sends one line a day for one reason, however often it is met, and the next on the next day' do
    stub_app { refusal(401, 'unauthorized') }
    website_account

    run
    23.times { run_later(1.hour) }
    expect(said.size).to eq(24)
    expect(lines.size).to eq(1)

    run_later(1.hour)
    expect(lines.grep(/refuses the signature/).size).to eq(2)
  end

  it 'has a line of its own for each reason, with the code where it has no words for it' do
    accounts = Array.new(4) { website_account }
    answers = { accounts[0].id => refusal(404), accounts[1].id => refusal(403, 'installation_mismatch'), accounts[2].id => refusal(422, 'invalid_request') }
    stub_app { |id, body| answers[id] || confirmation(id, body['state']) }

    run

    expect(lines).to contain_exactly(
      a_string_including("1 website account (#{accounts[0].id})", 'no such address'),
      a_string_including("1 website account (#{accounts[1].id})", 'another address than FRONTEND_URL'),
      a_string_including("1 website account (#{accounts[2].id})", 'it answered invalid_request.')
    )
  end

  it 'names ten accounts at most, and the number of all' do
    stub_app { refusal(404) }
    ids = Array.new(12) { website_account(website_url: nil).id }

    run

    expect(lines.sole).to include("12 website accounts (#{ids.first(10).join(', ')}, ...)")
  end

  it 'says that an account has waited for more than 24 hours, though nothing was refused' do
    stub_app { Errno::ECONNREFUSED.new }
    account = website_account

    run
    run_later(24.hours)
    expect(lines).to be_empty

    run_later(1.hour)
    expect(lines).to eq(["The store app has not confirmed 1 website account (#{account.id}) for more than 24 hours. " \
                         'Installation: https://helpdesk.example.test.'])

    3.times { run_later(1.hour) }
    expect(lines.size).to eq(1)

    stub_app
    run_later(1.day)
    expect(lines.size).to eq(1)
  end

  it 'counts the day from the change, not from what was confirmed before it' do
    stub_app
    account = website_account
    run
    travel(30.days)
    account.update!(status: :suspended)
    stub_app { Errno::ECONNREFUSED.new }

    run
    run_later(2.hours)

    expect(lines).to be_empty
  end

  it 'counts no day from a change that was undone before the app could be told of it' do
    stub_app
    account = website_account
    run
    with_modified_env(INCLAMO_APP_URL: nil) do
      account.update!(status: :suspended)
      run_later
      expect(notice_of(account).waiting_since).to eq(Time.current)
      account.update!(status: :active)
      run_later
    end
    expect(notice_of(account).waiting_since).to be_nil
    lines.clear

    travel(30.days)
    account.update!(status: :suspended)
    stub_app { Errno::ECONNREFUSED.new }
    run

    expect(notice_of(account).waiting_since).to eq(Time.current)
    expect(lines).to be_empty
  end

  it 'does not say that the app was not told of accounts it has confirmed, when the address is lost afterwards' do
    stub_app
    accounts = Array.new(2) { website_account }
    run

    with_modified_env(INCLAMO_APP_URL: nil) { run_later(1.hour) }

    expect(lines).to eq(["The store app is told nothing of 2 website accounts (#{accounts.map(&:id).join(', ')}): " \
                         'INCLAMO_APP_URL is not set, or is not an HTTPS address. Installation: https://helpdesk.example.test.'])
  end

  it 'says once a day that the address or the secret is missing, by the name of the setting, while there are website accounts' do
    2.times { website_account }

    with_modified_env(INCLAMO_APP_URL: nil) do
      run
      5.times { run_later(1.hour) }
    end
    expect(lines.sole).to include('2 website accounts', 'INCLAMO_APP_URL is not set')

    lines.clear
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: 'too-short-a-secret') { run_later(1.hour) }
    expect(lines.sole).to include('2 website accounts', 'INCLAMO_APP_PROVISIONING_SECRET is not set')
    expect(lines.join).not_to include('too-short-a-secret')
  end

  it 'has nothing to say of missing settings where there are no website accounts' do
    create(:account)

    with_modified_env(INCLAMO_APP_URL: nil, INCLAMO_APP_PROVISIONING_SECRET: nil) { run }

    expect(lines).to be_empty
  end

  it 'tells of a stopped account at once, and again within the hour when the chat did not take the line' do
    chat_is_up = false
    stub_request(:post, WebsiteAccountNoticeStubs::CHAT).to_return do |request|
      lines << JSON.parse(request.body).fetch('text') if chat_is_up
      { status: chat_is_up ? 200 : 503 }
    end
    stub_app { refusal(409, 'account_mismatch') }
    website_account
    run

    chat_is_up = true
    run_later
    expect(lines).to be_empty
    run_later(1.hour)
    expect(lines.sole).to include('another creation time', 'inclamo:website_accounts:retry')

    # The operator knows: it is not repeated every day.
    3.times { run_later(1.day) }
    expect(lines.size).to eq(1)
  end

  describe 'a site\'s address the app refused' do
    before { stub_app { |id, body| confirmation(id, body['state'], site_url: 'refused') } }

    # A line that names these accounts and no other.
    def names(*accounts)
      number = "#{accounts.size} website #{'account'.pluralize(accounts.size)}"
      a_string_including("told of #{number} (#{accounts.map(&:id).join(', ')}), and refused the address")
    end

    it 'is told of with the next line when the day had one already, and in no line after that' do
      first = website_account
      run
      # Minutes after the first and hours after it: both are too late for its line.
      soon = travel_to(start + 5.minutes) { website_account.tap { run } }
      later = travel_to(start + 2.hours) { website_account.tap { run } }
      expect(lines).to match([names(first)])

      travel_to(start + 2.hours)
      100.times { run_later(1.hour) }

      expect(said.size).to eq(3)
      expect(lines).to match([names(first), names(first, soon, later)])
    end

    it 'is told of within the hour when the chat did not take the line' do
      chat_is_up = false
      stub_request(:post, WebsiteAccountNoticeStubs::CHAT).to_return do |request|
        lines << JSON.parse(request.body).fetch('text') if chat_is_up
        { status: chat_is_up ? 200 : 503 }
      end
      account = website_account
      run
      chat_is_up = true
      100.times { run_later(1.hour) }

      expect(lines).to match([names(account)])
    end

    it 'is told of no more once it was corrected' do
      stub_request(:post, WebsiteAccountNoticeStubs::CHAT).to_return(status: 503)
      account = website_account
      run
      stub_app
      account.inboxes.sole.channel.update!(website_url: 'https://new.example')
      stub_request(:post, WebsiteAccountNoticeStubs::CHAT).to_return { |request| lines << request.body }
      3.times { run_later(1.hour) }

      expect(lines).to be_empty
    end
  end

  it 'names an account that stopped soon after the day\'s line in the next one' do
    stub_app { refusal(409, 'account_mismatch') }
    accounts = [website_account]
    run
    travel(5.minutes)
    accounts << website_account
    run
    100.times { run_later(1.hour) }

    expect(lines.size).to eq(2)
    expect(lines.last).to include("2 website accounts (#{accounts.map(&:id).join(', ')})")
  end

  it 'holds no secret, signature, email, name or website, in the chat and in the log' do
    stub_app { |id, _| id.even? ? refusal(401, 'unauthorized') : confirmation(id, 'active', site_url: 'refused') }
    2.times { website_account(name: 'Alex Example', support_email: 'alex@example.test', website_url: 'https://private-site.example') }

    log = logged { run }

    expect(lines.size).to eq(2)
    expect(log.scan('[inclamo alarm]').size).to eq(2)
    [lines.join, log].each do |text|
      expect(text).not_to include(ProvisioningRequests::SECRET)
      expect(text).not_to match(/sha256=|Alex Example|alex@example|private-site|hooks/)
    end
  end
end
