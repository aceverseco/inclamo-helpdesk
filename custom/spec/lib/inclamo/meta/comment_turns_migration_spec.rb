# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_turn_stubs')
require Rails.root.join('custom/db/migrate/20261224300000_add_ai_turns_to_inclamo_meta_comments')

# The tables hold their rules by themselves, whatever writes to them.
RSpec.describe 'The migration of the turns on comments' do # rubocop:disable RSpec/DescribeClass
  let(:connection) { ActiveRecord::Base.connection }
  let(:page) { set_up_comments(create_page_inbox(create(:account))) }
  let!(:question) do
    take_comments(page, remote_comment('1001_1'))
    stored_comment(page, '1001_1')
  end
  let(:turn) { { thread_id: question.thread_id, comment_id: question.id, asked_by: 'comment', thread_revision: 0 } }

  # In a savepoint of its own: a refused row leaves the example's transaction usable.
  def write(**facts)
    now = Time.current
    connection.transaction(requires_new: true) do
      Inclamo::MetaCommentTurn.insert!({ **turn, created_at: now, updated_at: now, **facts }) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  it 'runs down and up again' do
    present = lambda do
      columns = { inclamo_meta_comment_threads: %i[owner owned_since], inclamo_meta_comments: %i[tagged] }
      [connection.table_exists?(:inclamo_meta_comment_turns),
       *columns.flat_map { |table, names| names.map { |name| connection.column_exists?(table, name) } }].uniq
    end

    ActiveRecord::Migration.suppress_messages { AddAiTurnsToInclamoMetaComments.new.migrate(:down) }
    expect(present.call).to eq([false])

    ActiveRecord::Migration.suppress_messages { AddAiTurnsToInclamoMetaComments.new.migrate(:up) }
    expect(present.call).to eq([true])
  end

  it 'leaves every thread with the AI' do
    expect(question.thread).to have_attributes(owner: 'ai', owned_since: nil, assignee_id: nil, owner_revision: 0, handoff_reason: nil, urgent: false)
  end

  it 'lets a thread have one open turn, and as many ended ones as there were' do
    write(state: 'asked')
    %w[asked draft waiting sending].each { |state| expect { write(state: state) }.to raise_error(ActiveRecord::RecordNotUnique), state }

    (Inclamo::MetaCommentTurn::STATES - Inclamo::MetaCommentTurn::OPEN).each { |state| write(state: state) }
    expect(Inclamo::MetaCommentTurn.distinct.count(:uuid)).to eq(9)
  end

  it 'keeps an unknown state, an unknown beginning and an unknown owner out' do
    expect { write(state: 'published') }.to raise_error(ActiveRecord::StatementInvalid, /turns_state/)
    expect { write(asked_by: 'nobody') }.to raise_error(ActiveRecord::StatementInvalid, /turns_asked_by/)
    expect do
      connection.transaction(requires_new: true) { question.thread.update_columns(owner: 'bot') } # rubocop:disable Rails/SkipsModelValidations
    end.to raise_error(ActiveRecord::StatementInvalid, /threads_owner/)
  end

  it 'has the turns go with the setup, and a person go without them' do
    user = create(:user)
    Inclamo::Meta::ThreadOwnership.take(question.thread, user)
    write(user_id: user.id, state: 'rejected')
    connection.execute("DELETE FROM users WHERE id = #{user.id}")
    expect([question.thread.reload.assignee_id, question.thread.turns.sole.user_id]).to eq([nil, nil])

    connection.execute("DELETE FROM inclamo_meta_comment_sources WHERE id = #{page.id}")
    expect(Inclamo::MetaCommentTurn.count).to eq(0)
  end
end
