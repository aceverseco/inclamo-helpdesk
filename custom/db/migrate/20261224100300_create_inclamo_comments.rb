# frozen_string_literal: true

# A comment under a post (capability social-comments), held once per platform
# and id however often it is delivered. A comment without a thread is only
# counted on its post's card (written before the connection, or read too late)
# and keeps neither its text nor its author; the connected account's own
# comments are marked `own`.
class CreateInclamoComments < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_comments do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      t.references :post, null: false, index: false, foreign_key: { to_table: :inclamo_comment_posts, on_delete: :cascade }
      t.references :thread, null: true, foreign_key: { to_table: :inclamo_comment_threads, on_delete: :cascade }
      # The comment's message in the thread's conversation.
      t.references :message, null: true, foreign_key: { on_delete: :nullify }
      t.string :platform, null: false
      t.string :external_id, null: false
      # The comment this one answers, by the platform's id; empty at the first level.
      t.string :parent_external_id
      t.string :author_id
      t.string :author_name
      t.boolean :own, null: false, default: false
      t.text :text
      # photo, video, sticker: what the comment holds beside its text.
      t.string :attachment_type
      # When it was written on the platform, first read by the helpdesk, and edited.
      t.datetime :written_at
      t.datetime :first_read_at, null: false
      t.datetime :edited_at
      # visible, hidden, deleted_by_author, deleted_by_store
      t.string :state, null: false, default: 'visible'
      t.boolean :liked, null: false, default: false
      # Complete readings in a row that did not hold it.
      t.integer :missed_readings, null: false, default: 0
      # Where it was written, when that was an ad.
      t.boolean :from_ad, null: false, default: false
      t.string :ad_id

      # Our public reply, by the platform's id.
      t.string :reply_external_id
      # The one private message: empty, sending, sent, refused, unknown.
      t.string :private_message_state
      t.datetime :private_message_at
      # That message in the direct inbox.
      t.references :direct_message, null: true, foreign_key: { to_table: :messages, on_delete: :nullify }
      t.timestamps
    end

    add_index :inclamo_comments, [:platform, :external_id], unique: true
    add_index :inclamo_comments, [:post_id, :written_at]
  end
end
