# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/db/migrate/20261223100000_create_inclamo_meta_post_bindings')

# The table holds its rules by itself, whatever writes to it.
RSpec.describe 'The publication bindings migration' do # rubocop:disable RSpec/DescribeClass
  let(:connection) { ActiveRecord::Base.connection }
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account) }
  let(:table) { :inclamo_meta_post_bindings }

  after { Inclamo::MetaPostBinding.reset_column_information }

  # In a savepoint of its own: a refused row leaves the example's transaction usable.
  def insert_row(**facts)
    row = { account_id: account.id, network: 'facebook', source_id: '1', publication_id: '1_2', revision: 1,
            created_at: Time.current, updated_at: Time.current, **facts }
    connection.transaction(requires_new: true) { Inclamo::MetaPostBinding.insert!(row) } # rubocop:disable Rails/SkipsModelValidations
  end

  def quietly(&)
    ActiveRecord::Migration.suppress_messages(&)
  end

  it 'runs down and up again' do
    quietly { CreateInclamoMetaPostBindings.new.migrate(:down) }
    expect(connection.table_exists?(table)).to be(false)

    quietly { CreateInclamoMetaPostBindings.new.migrate(:up) }
    expect(connection.index_exists?(table, [:account_id, :network, :source_id, :publication_id], unique: true)).to be(true)
  end

  it 'keeps one row for a publication of an account' do
    insert_row
    insert_row(account_id: create(:account).id)
    insert_row(network: 'instagram')
    insert_row(source_id: '2')

    expect { insert_row }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'refuses two choices, an unknown network and a revision that never was' do
    expect { insert_row(product_gid: 'gid://shopify/Product/1', url: 'https://example.com/') }.to raise_error(ActiveRecord::StatementInvalid, /one_choice/)
    expect { insert_row(network: 'threads') }.to raise_error(ActiveRecord::StatementInvalid, /network/)
    expect { insert_row(revision: 0) }.to raise_error(ActiveRecord::StatementInvalid, /revision/)
  end

  it 'forgets a deleted person and goes with the account' do
    insert_row(updated_by_id: user.id)

    connection.execute("DELETE FROM account_users WHERE user_id = #{user.id}")
    connection.execute("DELETE FROM users WHERE id = #{user.id}")
    expect(Inclamo::MetaPostBinding.last.updated_by_id).to be_nil

    connection.execute("DELETE FROM accounts WHERE id = #{account.id}")
    expect(Inclamo::MetaPostBinding.where(account_id: account.id)).not_to exist
  end
end
