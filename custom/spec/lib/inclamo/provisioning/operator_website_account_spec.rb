# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require Rails.root.join('custom/spec/support/entry_requests')

# The operator's command that makes a website account (capability
# website-account): what it prints, whom it refuses, and that the link it
# prints is in no log.
RSpec.describe 'inclamo:website_accounts:make', type: :request do
  include_context 'with app provisioning'
  include EntryRequests

  let(:task) do
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    load Rails.root.join('custom/lib/tasks/inclamo_website_accounts.rake') unless Rake::Task.task_defined?('inclamo:website_accounts:make')
    Rake::Task['inclamo:website_accounts:make']
  end
  let(:person) { User.from_email('team@example.test') }

  # What the command prints on the operator's screen.
  def printed(email = 'team@example.test', website = 'example.com', language = 'uk', name: 'Olena Kovalenko')
    screen = StringIO.new
    before = $stdout
    $stdout = screen
    task.reenable
    task.invoke(email, website, language, name)
    screen.string
  ensure
    $stdout = before
  end

  def link_in(text)
    text[%r{^https://\S+$}]
  end

  def token_of(link)
    Rack::Utils.parse_query(URI(link).query).fetch('reset_password_token')
  end

  def set_password(link, password)
    put '/auth/password', params: { reset_password_token: token_of(link), password: password, password_confirmation: password }, as: :json
    response
  end

  # Everything the process logs while the block runs, the database's statements
  # included.
  def logged_at_debug
    log = StringIO.new
    capture = ActiveSupport::Logger.new(log, level: :debug)
    loggers = [Rails, ActiveRecord::Base, ActiveJob::Base]
    originals = loggers.map(&:logger)
    loggers.each { |owner| owner.logger = capture }
    yield
    log.string
  ensure
    loggers.zip(originals).each { |owner, original| owner.logger = original }
  end

  # Nothing is made, and the operator is told why.
  def expect_refused(reason, *)
    task.reenable
    expect { expect { task.invoke(*) }.to raise_error(SystemExit).and output(reason).to_stderr }
      .to not_change(User, :count).and not_change(Account, :count)
    expect(Inclamo::WebsiteAccount.count).to eq(0)
  end

  it 'makes the account as sign-up would, says the operator made it, and prints its number and a link to set a password' do
    text = printed

    account = Inclamo::WebsiteAccount.sole.account
    expect(text).to include("Account #{account.id} is made for https://example.com.")
    expect(account).to have_attributes(name: 'example.com', locale: 'uk', limits: { 'agents' => 5 })
    expect(account.inboxes.sole.channel.website_url).to eq('https://example.com')
    expect(account.administrators).to contain_exactly(person)
    expect(account.portals.sole).to be_archived
    expect(Inclamo::SiteMove.sole).to be_waiting.and have_attributes(account_id: account.id, asked_by: person)
    expect(person.name).to eq('Olena Kovalenko')
    expect(Inclamo::WebsiteAccount.sole).to have_attributes(made_via: 'operator', user_id: person.id, terms_version: nil, terms_accepted_at: nil)
    expect(link_in(text)).to start_with("#{ProvisioningRequests::HELPDESK_URL}/app/auth/password/edit?reset_password_token=")
  end

  it 'makes one for a person without a website, named after them, and asks for no site' do
    ['', nil, 'https://www.instagram.com/candles.lviv/'].each_with_index do |website, place|
      text = printed("person#{place}@example.test", website)

      account = Inclamo::WebsiteAccount.order(:id).last.account
      expect(text).to include("Account #{account.id} is made for a person without a website.")
      expect(account.name).to eq('Olena Kovalenko')
      expect(account.inboxes.sole.channel.website_url).to eq(ProvisioningRequests::HELPDESK_URL)
      expect(Inclamo::SiteMove.find_by(account_id: account.id)).to have_attributes(asked_at: nil, portal_id: be_present)
    end
  end

  it 'prints a link that works once and lets the person in' do
    link = link_in(printed)

    expect(set_password(link, 'OwnPassword1!')).to have_http_status(:ok)
    expect(set_password(link, 'AnotherPassword2!')).to have_http_status(:unprocessable_entity)

    post '/auth/sign_in', params: { email: 'team@example.test', password: 'OwnPassword1!' }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig('data', 'accounts').sole).to include('id' => Inclamo::WebsiteAccount.sole.account_id, 'role' => 'administrator')
  end

  it 'makes nothing the second time for the same person, and prints another link while they have no password' do
    first = printed
    number = Inclamo::WebsiteAccount.sole.account_id

    second = nil
    expect { second = printed('Team@example.test', 'other.example', 'en') }
      .to not_change(User, :count).and not_change(Account, :count).and not_change(Inclamo::WebsiteAccount, :count)

    expect(second).to include("Nothing was made: this person has an account of their own already, account #{number}.")
    expect(User.with_reset_password_token(token_of(link_in(second)))).to eq(person)
    expect(User.with_reset_password_token(token_of(link_in(first)))).to be_nil
  end

  it 'prints no link for a person who has a password and has signed in' do
    create(:user, email: 'team@example.test', sign_in_count: 1)

    text = printed

    expect(text).to eq("Account #{Inclamo::WebsiteAccount.sole.account_id} is made for https://example.com.\n")
    expect(person.reset_password_token).to be_nil
  end

  it 'prints the link and leaves it in no log, and the email in none either' do
    text = nil

    log = logged_at_debug { text = printed }

    expect(log).to include("[inclamo] website account made: account #{Inclamo::WebsiteAccount.sole.account_id}")
    expect(log).to include('INSERT INTO "inclamo_website_accounts"')
    expect(log).not_to include(token_of(link_in(text)))
    expect(log).not_to include('auth/password/edit')
    expect(log.lines.grep(/\[inclamo\]/).join).not_to include('team@example.test')
  end

  it 'needs no sign-up to be open' do
    with_modified_env(ENABLE_ACCOUNT_SIGNUP: 'false') { printed }

    expect(Inclamo::WebsiteAccount.count).to eq(1)
  end

  it 'refuses what it cannot read' do
    expect_refused(/Not made: "example\.com" does not read as an email/, 'example.com', 'team@example.test', 'uk')
    expect_refused(/Not made: "" does not read as an email/)
    expect_refused(/Not made: "example" does not read as a website/, 'team@example.test', 'example', 'uk')
    expect_refused(/Not made: "" is not a language/, 'team@example.test')
    expect_refused(/Not made: "xx" is not a language/, 'team@example.test', 'example.com', 'xx')
    expect_refused(/Not made: "" is not a language/, 'team@example.test', 'example.com')
  end

  it 'refuses without the name visitors of the website will see' do
    ['', ' '].each { |name| expect_refused(/Not made: the name of the person is missing/, 'team@example.test', 'example.com', 'uk', name) }
    expect_refused(/visitors of the website see it in the chat\. Give it last, as "en,Olena Kovalenko"/, 'team@example.test', 'example.com', 'uk')
  end

  it 'takes a website in any alphabet and says it back as it was written' do
    expect(printed('team@example.test', 'Магазин.укр/каталог')).to include('is made for https://магазин.укр.')

    expect(Inclamo::WebsiteAccount.sole.account.inboxes.sole.channel.website_url).to eq('https://xn--80aairftm.xn--j1amh')
  end

  it 'is refused on an installation without the store app\'s secret, or with one too short to be it' do
    [nil, '', 'short'].each do |secret|
      with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: secret) do
        expect_refused(/Not made: website accounts are for a hosted installation/, 'team@example.test', 'example.com', 'uk', 'Olena')
      end
    end
  end

  it 'tells the operator of a failure, and the log without the email, and makes all the next time' do
    allow(Inclamo::Provisioning::WebsiteInbox).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, 'gone')

    log = logged do
      expect_refused(/The command failed: ActiveRecord::StatementInvalid: gone\. Run it again/, 'team@example.test', 'example.com', 'uk', 'Olena')
    end
    expect(log).to include('[inclamo] website account command failed: ActiveRecord::StatementInvalid')
    # Chatwoot itself names the address of each new user, as it enqueues the search for their picture.
    expect(log.lines.grep_v(/Enqueued Avatar::AvatarFromGravatarJob/).join).not_to include('team@example.test')

    allow(Inclamo::Provisioning::WebsiteInbox).to receive(:create!).and_call_original
    expect(printed).to include('is made for https://example.com')
  end
end
