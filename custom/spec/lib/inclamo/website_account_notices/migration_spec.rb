# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/db/migrate/20261229115000_create_inclamo_website_account_notices')
require Rails.root.join('custom/db/migrate/20261229120000_add_asked_to_wait_at_to_inclamo_website_account_notices')

# The table of what the store app was told: gone and back again with its rules,
# and without a foreign key, since its rows outlive their accounts.
RSpec.describe 'The website account notices migration' do # rubocop:disable RSpec/DescribeClass
  let(:connection) { ActiveRecord::Base.connection }
  let(:table) { :inclamo_website_account_notices }

  after { Inclamo::WebsiteAccountNotice.reset_column_information }

  it 'runs down and up again' do
    ActiveRecord::Migration.suppress_messages { CreateInclamoWebsiteAccountNotices.new.migrate(:down) }
    expect(connection.table_exists?(table)).to be(false)

    ActiveRecord::Migration.suppress_messages { CreateInclamoWebsiteAccountNotices.new.migrate(:up) }
    expect(connection.index_exists?(table, :account_id, unique: true)).to be(true)
    expect(connection.foreign_keys(table)).to be_empty
    expect(connection.check_constraints(table).map(&:name))
      .to contain_exactly('inclamo_website_account_notices_confirmed_state', 'inclamo_website_account_notices_sending_state',
                          'inclamo_website_account_notices_request_id')
  end

  it 'has no column for a person, a name or an address in words' do
    expect(connection.columns(table).map(&:name))
      .to contain_exactly('id', 'account_id', 'account_created_at', 'confirmed_state', 'confirmed_address', 'sending_state', 'request_id',
                          'unread_address', 'address_again_at', 'attempts', 'last_code', 'next_attempt_at', 'held_until', 'stopped_at',
                          'waiting_since', 'created_at', 'updated_at', 'asked_to_wait_at')
  end

  it 'gains and loses the time the app was asked to wait at' do
    ActiveRecord::Migration.suppress_messages { AddAskedToWaitAtToInclamoWebsiteAccountNotices.new.migrate(:down) }
    expect(connection.column_exists?(table, :asked_to_wait_at)).to be(false)

    ActiveRecord::Migration.suppress_messages { AddAskedToWaitAtToInclamoWebsiteAccountNotices.new.migrate(:up) }
    expect(connection.column_exists?(table, :asked_to_wait_at, :datetime)).to be(true)
  end
end
