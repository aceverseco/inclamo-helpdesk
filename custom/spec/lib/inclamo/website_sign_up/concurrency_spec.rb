# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')
require Rails.root.join('custom/spec/support/website_sign_up_requests')

# Two people, or one person twice, at the same moment. Each has a database
# connection of its own and has to see the other's commit, so these examples
# run outside a transaction and remove what they made.
RSpec.describe Inclamo::WebsiteSignUp::Admission do
  self.use_transactional_tests = false

  let(:key) { SecureRandom.hex(4) }
  let(:emails) { %w[first second].map { |name| "#{name}-#{key}@gmail.com" } }
  let(:hosts) { %w[first second].map { |name| "#{name}-#{key}.example" } }
  let(:accounts) { Account.where(name: hosts) }

  around do |example|
    enabled = Rack::Attack.enabled
    Rack::Attack.enabled = true
    with_modified_env(WebsiteSignUpRequests::SETTINGS.merge(
                        INCLAMO_APP_PROVISIONING_SECRET: ProvisioningRequests::SECRET, FRONTEND_URL: ProvisioningRequests::HELPDESK_URL,
                        INCLAMO_GOOGLE_CLIENT_ID: GoogleSignInRequests::CLIENT_ID, INCLAMO_GOOGLE_CLIENT_SECRET: GoogleSignInRequests::CLIENT_SECRET,
                        ALERT_WEBHOOK_URL: nil
                      )) { example.run }
  ensure
    Rack::Attack.enabled = enabled
  end

  before { allow(Resolv::DNS).to receive(:open).and_return([]) }

  after do
    users = User.where(email: emails).to_a
    Inclamo::ProvisioningEvent.where(user_id: users.map(&:id)).delete_all
    accounts.to_a.each do |account|
      Channel::WebWidget.where(account_id: account.id).delete_all
      remove_account(account)
    end
    NotificationSetting.where(user_id: users.map(&:id)).delete_all
    AccessToken.where(owner: users).delete_all
    User.where(id: users.map(&:id)).delete_all
  end

  def attempt(email, host)
    identity = instance_double(Inclamo::GoogleSignIn::Identity, email: email, name: 'Alex Example', google_mailbox?: true)
    carried = { 'website' => "https://#{host}", 'language' => 'en', 'terms_version' => '2026-12', 'terms_accepted_at' => Time.current.iso8601 }
    -> { described_class.new(identity, carried).call }
  end

  # The first is held inside its transaction, before its account is made, so
  # the second certainly arrives while nothing of the first is committed.
  def both_at_once(first, second)
    waited, *results = one_held(AccountBuilder, :new, first, second)
    expect(waited).to be(true)
    results
  end

  it 'lets one of two people have the last place of the day' do
    today = Inclamo::WebsiteAccount.where.not(made_via: 'operator').where(created_at: Time.now.utc.beginning_of_day..).count

    first, second = with_modified_env(INCLAMO_SIGNUP_DAILY_LIMIT: (today + 1).to_s) do
      both_at_once(attempt(emails.first, hosts.first), attempt(emails.last, hosts.last))
    end

    expect([first.outcome, second.outcome]).to eq(%i[signed_in too_many_today])
    expect(accounts.sole.name).to eq(hosts.first)
    expect(User.where(email: emails).pluck(:email)).to eq([emails.first])
  end

  it 'makes one user and one account for one person, and both attempts are signed in to it' do
    first, second = both_at_once(attempt(emails.first, hosts.first), attempt(emails.first, hosts.last))

    expect([first, second].map(&:outcome)).to eq(%i[signed_in signed_in])
    expect([first, second].map(&:made)).to eq([true, false])
    expect(second.user).to eq(first.user)
    expect(accounts.sole.name).to eq(hosts.first)
    expect(AccountUser.where(user_id: first.user.id).sole).to have_attributes(account_id: accounts.sole.id, active_at: be_present)
  end
end
