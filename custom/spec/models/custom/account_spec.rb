# frozen_string_literal: true

require 'rails_helper'

# The account's own user limit in place of the installation's, as Chatwoot's
# check of a new user reads it (Inclamo::UserLimit).
RSpec.describe Custom::Account do
  it 'is prepended to Account through the extension hook' do
    expect(Account.ancestors.index(described_class)).to be < Account.ancestors.index(Account)
  end

  it 'answers the limit the account has for its users and Chatwoot\'s own for the rest' do
    account = create(:account, limits: { 'agents' => 5 })

    expect(account.usage_limits).to eq(agents: 5, inboxes: ChatwootApp.max_limit)
  end

  it 'answers the installation\'s limit for an account without one' do
    expect(create(:account).usage_limits).to eq(agents: ChatwootApp.max_limit, inboxes: ChatwootApp.max_limit)
  end

  it 'lets a user in below the limit and refuses one at it, through Chatwoot\'s own builder' do
    account = create(:account, limits: { 'agents' => 2 })
    admin = create(:user, account: account, role: :administrator)
    build = ->(email) { AgentBuilder.new(email: email, inviter: admin, account: account).perform }

    expect { build.call('second@example.test') }.to change(AccountUser, :count).by(1)
    expect { build.call('third@example.test') }.to raise_error(AgentBuilder::LimitExceededError)
    expect(account.account_users.count).to eq(2)
  end

  it 'keeps a new limit and removes it' do
    account = create(:account, limits: { 'inboxes' => 3 })

    Inclamo::UserLimit.write!(account, 5)
    expect(account.reload.limits).to eq('inboxes' => 3, 'agents' => 5)
    Inclamo::UserLimit.write!(account, nil)
    expect(account.reload.limits).to eq('inboxes' => 3)
  end
end
