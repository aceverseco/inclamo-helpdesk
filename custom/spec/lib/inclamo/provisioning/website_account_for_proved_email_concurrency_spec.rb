# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')

# Two attempts for one person at the same moment. Each has a database
# connection of its own and has to see the other's commit, so these examples
# run outside a transaction and remove what they made.
RSpec.describe Inclamo::Provisioning::WebsiteAccountForProvedEmail do
  self.use_transactional_tests = false

  let(:key) { SecureRandom.hex(4) }
  let(:email) { "website-#{key}@example.test" }
  let(:websites) { %w[first second].map { |name| "https://#{name}-#{key}.example" } }
  let(:accounts) { Account.where(name: websites.map { |website| URI.parse(website).host }) }

  def attempt(website_url)
    -> { described_class.new(email: email, website_url: website_url, language: 'en', made_via: 'operator').call }
  end

  # The first is held inside its transaction, after it has the user, so the
  # second certainly arrives while nothing of the first is committed.
  def both_at_once
    waited, first, second = one_held(AccountBuilder, :new, *websites.map { |website| attempt(website) })
    expect(waited).to be(true)
    [first, second]
  end

  after do
    users = User.where(email: email).to_a
    Inclamo::ProvisioningEvent.where(user_id: users.map(&:id)).delete_all
    accounts.to_a.each do |account|
      Channel::WebWidget.where(account_id: account.id).delete_all
      remove_account(account)
    end
    NotificationSetting.where(user_id: users.map(&:id)).delete_all
    AccessToken.where(owner: users).delete_all
    User.where(id: users.map(&:id)).delete_all
  end

  # Both end with the account the first made for the one user there is.
  def expect_one_account(first, second)
    expect([first.outcome, second.outcome]).to eq(%w[made existed])
    expect(second.account).to eq(first.account)
    user = User.where(email: email).sole
    expect(accounts.sole).to eq(first.account)
    expect(AccountUser.where(user_id: user.id).sole).to have_attributes(account_id: first.account.id, role: 'administrator', inviter_id: nil)
    expect(Inclamo::WebsiteAccount.where(user_id: user.id).sole.account_id).to eq(first.account.id)
  end

  it 'leaves one user and one account for a new person' do
    first, second = both_at_once

    expect_one_account(first, second)
    expect([first.no_password, second.no_password]).to eq([true, false])
  end

  it 'leaves one account for a person whose user is there and confirmed' do
    create(:user, email: email)

    first, second = both_at_once

    expect_one_account(first, second)
  end

  it 'makes a person who never confirmed the email safe once' do
    user = create(:user, email: email, skip_confirmation: false)

    first, second = both_at_once

    expect_one_account(first, second)
    expect(Inclamo::ProvisioningEvent.where(user_id: user.id).pluck(:outcome, :account_id)).to eq([['user_claimed', first.account.id]])
  end
end
