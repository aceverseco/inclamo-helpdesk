# frozen_string_literal: true

# Who answers a shopper's comments, the AI, the team or one person, and the
# AI's turns on them (capabilities meta-comment-handoff, meta-comment-agent and
# meta-comment-drafts).
class AddAiTurnsToInclamoMetaComments < ActiveRecord::Migration[7.1]
  def change
    change_threads
    create_turns
    # The questions nobody has asked the AI about are looked for every minute.
    add_index :inclamo_meta_comments, :created_at, where: "kind = 'question' AND state = 'visible' AND answered_at IS NULL",
                                                   name: 'index_inclamo_meta_comments_waiting'
    # Where the text has the name of somebody it tags, [[0, 11]] for the first
    # eleven characters: no name of theirs is kept for it, and none goes further.
    add_column :inclamo_meta_comments, :tagged, :jsonb, null: false, default: []
    # And so are the replies nobody knows the end of.
    add_index :inclamo_meta_comment_actions, :updated_at, where: "state IN ('sending', 'unknown')", name: 'index_inclamo_meta_comment_actions_open'
  end

  private

  # `owner_revision` is raised by every change of the owner: what was prepared
  # before it is never sent. `owned_since` is when that was, empty before the
  # first one.
  def change_threads
    change_table :inclamo_meta_comment_threads, bulk: true do |t|
      t.string :owner, null: false, default: 'ai'
      t.references :assignee, foreign_key: { to_table: :users, on_delete: :nullify }
      t.integer :owner_revision, null: false, default: 0
      t.datetime :owned_since
      t.string :handoff_reason
      t.boolean :urgent, null: false, default: false
    end
    add_check_constraint :inclamo_meta_comment_threads, "owner IN ('ai', 'team', 'person')", name: 'inclamo_meta_comment_threads_owner'
  end

  # One question to the AI service and what became of its answer. `covers`: our
  # ids of the comments it answers, `comment` the one the reply goes to. The
  # revisions are those of the moment it was asked, `action` its reply at Meta.
  def create_turns
    create_table :inclamo_meta_comment_turns do |t|
      t.uuid :uuid, null: false, default: -> { 'gen_random_uuid()' }
      t.references :thread, null: false, foreign_key: { to_table: :inclamo_meta_comment_threads, on_delete: :cascade }
      t.references :comment, null: false, foreign_key: { to_table: :inclamo_meta_comments, on_delete: :cascade }
      t.jsonb :covers, null: false, default: []
      t.string :asked_by, null: false
      # Who asked for a draft; empty when the comment itself did.
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :state, null: false, default: 'asked'
      t.string :category
      # Without the marker, which the helpdesk puts at its end when it is sent.
      t.text :text
      t.string :language
      t.boolean :edited, null: false, default: false
      t.string :problem
      t.datetime :due_at
      t.integer :thread_revision, null: false
      t.integer :binding_revision, null: false, default: 0
      t.references :action, foreign_key: { to_table: :inclamo_meta_comment_actions, on_delete: :nullify }
      t.timestamps
    end
    add_index :inclamo_meta_comment_turns, :uuid, unique: true
    add_index :inclamo_meta_comment_turns, :thread_id, unique: true, where: "state IN ('asked', 'draft', 'waiting', 'sending')",
                                                       name: 'index_inclamo_meta_comment_turns_open'
    add_index :inclamo_meta_comment_turns, [:state, :due_at], where: "state IN ('asked', 'waiting', 'sending', 'unknown')",
                                                              name: 'index_inclamo_meta_comment_turns_at_work'
    add_check_constraint :inclamo_meta_comment_turns, "asked_by IN ('comment', 'person')", name: 'inclamo_meta_comment_turns_asked_by'
    add_check_constraint :inclamo_meta_comment_turns,
                         "state IN ('asked', 'draft', 'waiting', 'sending', 'sent', 'rejected', 'skipped', 'handed', 'stale', 'cancelled', " \
                         "'failed', 'unknown')", name: 'inclamo_meta_comment_turns_state'
  end
end
