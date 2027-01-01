# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/db/migrate/20261229100000_create_inclamo_website_accounts')

# The table of the accounts that belong to a website: gone and back again with
# its foreign keys and its rules.
RSpec.describe 'The website accounts migration' do # rubocop:disable RSpec/DescribeClass
  let(:connection) { ActiveRecord::Base.connection }

  after { Inclamo::WebsiteAccount.reset_column_information }

  it 'runs down and up again' do
    ActiveRecord::Migration.suppress_messages { CreateInclamoWebsiteAccounts.new.migrate(:down) }
    expect(connection.table_exists?(:inclamo_website_accounts)).to be(false)

    ActiveRecord::Migration.suppress_messages { CreateInclamoWebsiteAccounts.new.migrate(:up) }
    expect(connection.table_exists?(:inclamo_website_accounts)).to be(true)
    expect(connection.index_exists?(:inclamo_website_accounts, :account_id, unique: true)).to be(true)
    expect(connection.foreign_keys(:inclamo_website_accounts).to_h { |key| [key.column, [key.to_table, key.on_delete]] })
      .to eq('account_id' => ['accounts', :cascade], 'user_id' => ['users', :nullify])
    expect(connection.check_constraints(:inclamo_website_accounts).map(&:name))
      .to contain_exactly('inclamo_website_accounts_made_via', 'inclamo_website_accounts_terms')
  end
end
