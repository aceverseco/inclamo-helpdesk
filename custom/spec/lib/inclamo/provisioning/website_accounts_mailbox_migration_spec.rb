# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/db/migrate/20261229200000_add_mailbox_digest_to_inclamo_website_accounts')

# The mailbox of a website account: a column that comes and goes, and that the
# accounts made before it get from their user.
RSpec.describe 'The migration of the website accounts\' mailboxes' do # rubocop:disable RSpec/DescribeClass
  let(:connection) { ActiveRecord::Base.connection }
  let(:user) { create(:user, email: 'na.me@gmail.com') }

  after { Inclamo::WebsiteAccount.reset_column_information }

  def run(direction)
    ActiveRecord::Migration.suppress_messages { AddMailboxDigestToInclamoWebsiteAccounts.new.migrate(direction) }
    Inclamo::WebsiteAccount.reset_column_information
  end

  def website_account(user)
    account = create(:account)
    create(:account_user, account: account, user: user, role: :administrator) if user
    Inclamo::WebsiteAccount.create!(account: account, user: user, made_via: 'google', language: 'en', terms_version: '2026-12',
                                    terms_accepted_at: Time.current)
  end

  it 'runs down and up again, and an account made with Google before it is known by its mailbox' do
    run(:down)
    expect(connection.column_exists?(:inclamo_website_accounts, :mailbox_digest)).to be(false)
    made_before = website_account(user)
    without_user = website_account(nil)

    run(:up)

    expect(connection.index_exists?(:inclamo_website_accounts, :mailbox_digest)).to be(true)
    expect(Inclamo::WebsiteAccount.of_mailbox('name+shop@gmail.com')).to eq(made_before)
    expect(Inclamo::WebsiteAccount.find(without_user.id).mailbox_digest).to be_nil
  end
end
