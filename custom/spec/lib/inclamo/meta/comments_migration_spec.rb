# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comment_stubs')
require Rails.root.join('custom/db/migrate/20261224100000_create_inclamo_meta_comments')
require Rails.root.join('custom/db/migrate/20261224300000_add_ai_turns_to_inclamo_meta_comments')

# The tables of the comments hold their rules by themselves, whatever writes to them.
RSpec.describe 'The comments migration' do # rubocop:disable RSpec/DescribeClass
  let(:connection) { ActiveRecord::Base.connection }
  let(:tables) { %w[comments comment_posts comment_threads comment_actions comment_events].map { |name| "inclamo_meta_#{name}" } }
  let(:page) { set_up_comments(create_page_inbox(create(:account))) }

  def present
    tables.map { |table| connection.table_exists?(table) }.uniq
  end

  # In a savepoint of its own: a refused row leaves the example's transaction usable.
  def write(model, **facts)
    now = Time.current
    connection.transaction(requires_new: true) { model.insert!({ created_at: now, updated_at: now, **facts }) } # rubocop:disable Rails/SkipsModelValidations
  end

  it "runs down and up again, after the AI's turns on the comments" do
    ActiveRecord::Migration.suppress_messages { [AddAiTurnsToInclamoMetaComments, CreateInclamoMetaComments].each { |one| one.new.migrate(:down) } }
    expect(present).to eq([false])
    expect(connection.column_exists?(:inclamo_meta_comment_sources, :refreshed_at)).to be(false)

    ActiveRecord::Migration.suppress_messages { [CreateInclamoMetaComments, AddAiTurnsToInclamoMetaComments].each { |one| one.new.migrate(:up) } }
    expect(present).to eq([true])
  end

  it 'keeps a comment once in a setup, and an unknown kind or state out' do
    row = { meta_comment_source_id: page.id, external_id: '1001_1', kind: 'question' }
    write(Inclamo::MetaComment, **row)

    expect { write(Inclamo::MetaComment, **row) }.to raise_error(ActiveRecord::RecordNotUnique)
    expect { write(Inclamo::MetaComment, **row, external_id: '2', kind: 'spam') }.to raise_error(ActiveRecord::StatementInvalid, /comments_kind/)
    expect { write(Inclamo::MetaComment, **row, external_id: '2', state: 'gone') }.to raise_error(ActiveRecord::StatementInvalid, /comments_state/)
  end

  it 'keeps a notice of Meta once' do
    row = { network: 'facebook', source_id: '1', comment_id: '1001_1', verb: 'written', sent_at: Time.utc(2026, 12, 2) }
    write(Inclamo::MetaCommentEvent, **row)

    expect { write(Inclamo::MetaCommentEvent, **row) }.to raise_error(ActiveRecord::RecordNotUnique)
    expect { write(Inclamo::MetaCommentEvent, **row, verb: 'removed') }.not_to raise_error
  end

  it 'has everything go with the setup' do
    take_comments(page, remote_comment('1001_1'))
    stored_comment(page, '1001_1').actions.create!(operation_id: 'one', kind: 'reply', text: 'Yes')
    connection.execute("DELETE FROM inclamo_meta_comment_sources WHERE id = #{page.id}")

    left = [Inclamo::MetaCommentPost, Inclamo::MetaCommentThread, Inclamo::MetaComment, Inclamo::MetaCommentAction].map(&:count)
    expect(left).to eq([0, 0, 0, 0])
  end
end
