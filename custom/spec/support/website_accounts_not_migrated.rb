# frozen_string_literal: true

require Rails.root.join('custom/db/migrate/20261229100000_create_inclamo_website_accounts')

# The database as it is while a new image runs and its migrations have not: the
# table of website accounts is not made yet, and the overlay's record says so.
# The example's transaction gives both back.
RSpec.shared_context 'without the table of website accounts' do
  before do
    ActiveRecord::Migration.suppress_messages { CreateInclamoWebsiteAccounts.new.migrate(:down) }
    ActiveRecord::Base.connection.exec_delete("DELETE FROM #{Inclamo::Overlay::Migrations::TABLE} WHERE version = '20261229100000'")
  end

  after { Inclamo::WebsiteAccount.reset_column_information }
end
