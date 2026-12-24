# frozen_string_literal: true

# The comments taken in under the posts and Reels of a source that an
# administrator set up (capability meta-comment-intake). They live beside
# Chatwoot's conversations and never in them: no contact, inbox message, SLA
# timer, macro or automation rule sees a comment. Everything here belongs to
# the setup (inclamo_meta_comment_sources) and goes with it.
class CreateInclamoMetaComments < ActiveRecord::Migration[7.1]
  def change
    change_table :inclamo_meta_comment_sources, bulk: true do |t|
      # When Meta was last asked for new comments and what stood in the way.
      t.datetime :refreshed_at
      t.string :refresh_problem
    end

    create_posts
    create_threads
    create_comments
    create_actions
    create_events
  end

  private

  # A publication somebody commented on, as Meta showed it last. `read_until`:
  # everything written under it by then has been read.
  def create_posts
    create_table :inclamo_meta_comment_posts do |t|
      t.references :meta_comment_source, null: false, index: false, foreign_key: { to_table: :inclamo_meta_comment_sources, on_delete: :cascade }
      t.string :publication_id, null: false
      t.string :kind, null: false, default: 'post'
      t.text :caption
      t.text :permalink
      t.text :preview_url
      t.datetime :published_at
      t.datetime :read_until
      t.timestamps
    end
    add_index :inclamo_meta_comment_posts, [:meta_comment_source_id, :publication_id],
              unique: true, name: 'index_inclamo_meta_comment_posts_publication'
  end

  # One shopper under one publication. `author_key` is Meta's id of the author
  # or, while Meta does not name them, the comment itself: two people are never
  # put together by a name.
  def create_threads
    create_table :inclamo_meta_comment_threads do |t|
      t.references :account, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :meta_comment_source, null: false, index: false, foreign_key: { to_table: :inclamo_meta_comment_sources, on_delete: :cascade }
      t.references :post, null: false, foreign_key: { to_table: :inclamo_meta_comment_posts, on_delete: :cascade }
      t.string :author_key, null: false
      t.string :author_name
      t.datetime :last_comment_at, null: false
      t.timestamps
    end
    add_index :inclamo_meta_comment_threads, [:meta_comment_source_id, :post_id, :author_key],
              unique: true, name: 'index_inclamo_meta_comment_threads_author'
    add_index :inclamo_meta_comment_threads, [:account_id, :last_comment_at, :id], name: 'index_inclamo_meta_comment_threads_latest'
  end

  # A row without a thread is only a mark: a comment deleted before it was
  # taken in, so that a late notice of it brings nothing back. `asked_at`: when
  # Meta was last asked for the comment itself and not for a list.
  def create_comments
    create_table :inclamo_meta_comments do |t|
      t.references :meta_comment_source, null: false, index: false, foreign_key: { to_table: :inclamo_meta_comment_sources, on_delete: :cascade }
      t.references :thread, foreign_key: { to_table: :inclamo_meta_comment_threads, on_delete: :cascade }
      t.string :external_id, null: false
      t.string :parent_external_id
      t.string :kind, null: false
      t.text :text
      t.string :attachment_type
      t.text :permalink
      t.datetime :written_at
      t.string :state, null: false, default: 'visible'
      t.datetime :answered_at
      t.datetime :asked_at
      t.timestamps
    end
    add_index :inclamo_meta_comments, [:meta_comment_source_id, :external_id], unique: true, name: 'index_inclamo_meta_comments_external'
    add_check_constraint :inclamo_meta_comments, "kind IN ('question', 'aside', 'unplaced', 'store')", name: 'inclamo_meta_comments_kind'
    add_check_constraint :inclamo_meta_comments, "state IN ('visible', 'hidden', 'deleted')", name: 'inclamo_meta_comments_state'
  end

  # What the helpdesk asked Meta to do with a comment, written down before
  # Meta is called. `operation_id` is the browser's: the same one twice is the
  # same reply.
  def create_actions
    create_table :inclamo_meta_comment_actions do |t|
      t.references :comment, null: false, index: false, foreign_key: { to_table: :inclamo_meta_comments, on_delete: :cascade }
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :operation_id, null: false
      t.string :kind, null: false
      t.text :text
      t.string :state, null: false, default: 'sending'
      t.string :problem
      t.string :external_id
      t.timestamps
    end
    add_index :inclamo_meta_comment_actions, [:comment_id, :operation_id], unique: true, name: 'index_inclamo_meta_comment_actions_operation'
    add_check_constraint :inclamo_meta_comment_actions, "kind IN ('reply', 'hide', 'show', 'delete')", name: 'inclamo_meta_comment_actions_kind'
    add_check_constraint :inclamo_meta_comment_actions, "state IN ('sending', 'done', 'refused', 'unknown')",
                         name: 'inclamo_meta_comment_actions_state'
  end

  # Meta's notices of comments, written before Meta is told they were taken.
  # Only ids: the comment itself is read from Meta afterwards.
  def create_events
    create_table :inclamo_meta_comment_events do |t|
      t.string :network, null: false
      t.string :source_id, null: false
      t.string :publication_id
      t.string :comment_id, null: false
      t.string :verb, null: false
      t.datetime :sent_at, null: false
      t.datetime :done_at
      t.timestamps
    end
    add_index :inclamo_meta_comment_events, [:network, :source_id, :comment_id, :verb, :sent_at],
              unique: true, name: 'index_inclamo_meta_comment_events_notice'
    add_index :inclamo_meta_comment_events, :created_at, where: 'done_at IS NULL', name: 'index_inclamo_meta_comment_events_waiting'
  end
end
