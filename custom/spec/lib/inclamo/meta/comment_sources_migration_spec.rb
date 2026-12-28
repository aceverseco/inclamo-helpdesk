# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/db/migrate/20261223200000_create_inclamo_meta_comment_sources')
require Rails.root.join('custom/db/migrate/20261224100000_create_inclamo_meta_comments')
require Rails.root.join('custom/db/migrate/20261224300000_add_ai_turns_to_inclamo_meta_comments')
require Rails.root.join('custom/db/migrate/20261224310000_add_no_answer_to_inclamo_meta_comment_sources')
require Rails.root.join('custom/db/migrate/20261226100000_add_username_to_inclamo_meta_comment_sources')

# The table holds its rules by itself, whatever writes to it.
RSpec.describe 'The comment sources migration' do # rubocop:disable RSpec/DescribeClass
  let(:connection) { ActiveRecord::Base.connection }
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:table) { :inclamo_meta_comment_sources }

  after { Inclamo::MetaCommentSource.reset_column_information }

  # In a savepoint of its own: a refused row leaves the example's transaction usable.
  def insert_row(**facts)
    row = { account_id: account.id, inbox_id: inbox.id, network: 'facebook', source_id: '1', modes: {}, activated_at: Time.current,
            created_at: Time.current, updated_at: Time.current, **facts }
    connection.transaction(requires_new: true) { Inclamo::MetaCommentSource.insert!(row) } # rubocop:disable Rails/SkipsModelValidations
  end

  def quietly(&)
    ActiveRecord::Migration.suppress_messages(&)
  end

  it 'runs down and up again, after the comments that belong to the sources' do
    all = [CreateInclamoMetaCommentSources, CreateInclamoMetaComments, AddAiTurnsToInclamoMetaComments, AddNoAnswerToInclamoMetaCommentSources,
           AddUsernameToInclamoMetaCommentSources]
    quietly { all.reverse_each { |one| one.new.migrate(:down) } }
    expect(connection.table_exists?(table)).to be(false)

    quietly { all.each { |one| one.new.migrate(:up) } }
    expect(connection.index_exists?(table, [:account_id, :network, :source_id], unique: true)).to be(true)
    expect(%i[no_answer username].map { |column| connection.column_exists?(table, column) }).to eq([true, true])
  end

  it 'gives what the AI has no answer to to the team where comments were set up before there was a choice' do
    quietly { AddNoAnswerToInclamoMetaCommentSources.new.migrate(:down) }
    Inclamo::MetaCommentSource.reset_column_information
    insert_row

    quietly { AddNoAnswerToInclamoMetaCommentSources.new.migrate(:up) }
    Inclamo::MetaCommentSource.reset_column_information
    expect(Inclamo::MetaCommentSource.sole.no_answer).to eq('staff')
  end

  it 'keeps one row for a source of an account' do
    insert_row
    insert_row(network: 'instagram')
    insert_row(source_id: '2')
    insert_row(account_id: create(:account).id)

    expect { insert_row(inbox_id: create(:inbox, account: account).id) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'refuses an unknown network, an unknown state of the subscription, a source that never started and an unknown answer to having none' do
    expect { insert_row(network: 'tiktok') }.to raise_error(ActiveRecord::StatementInvalid, /sources_network/)
    expect { insert_row(subscription_status: 'fine') }.to raise_error(ActiveRecord::StatementInvalid, /subscription_status/)
    expect { insert_row(activated_at: nil) }.to raise_error(ActiveRecord::NotNullViolation)
    expect { insert_row(no_answer: 'draft') }.to raise_error(ActiveRecord::StatementInvalid, /sources_no_answer/)
    expect { insert_row(no_answer: nil) }.to raise_error(ActiveRecord::NotNullViolation)
  end

  it 'goes with the inbox and with the account' do
    insert_row
    connection.execute("DELETE FROM inboxes WHERE id = #{inbox.id}")
    expect(Inclamo::MetaCommentSource.count).to eq(0)

    insert_row(inbox_id: create(:inbox).id)
    connection.execute("DELETE FROM accounts WHERE id = #{account.id}")
    expect(Inclamo::MetaCommentSource.count).to eq(0)
  end
end
