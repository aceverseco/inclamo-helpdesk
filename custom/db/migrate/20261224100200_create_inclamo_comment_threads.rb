# frozen_string_literal: true

# One commenter under one post, and the conversation that holds what they
# wrote there (capability social-comments). The commenter is a contact by the
# platform's id: the row goes with the contact's inbox entry, which follows a
# merge of contacts. A deleted conversation leaves the row, so that a poll does
# not bring its comments back as new ones.
class CreateInclamoCommentThreads < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_comment_threads do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      t.references :post, null: false, index: false, foreign_key: { to_table: :inclamo_comment_posts, on_delete: :cascade }
      t.references :contact_inbox, null: false, foreign_key: { on_delete: :cascade }
      t.references :conversation, null: true, foreign_key: { on_delete: :nullify }, index: { unique: true }
      # The platform's id of the commenter.
      t.string :author_id, null: false
      t.timestamps
    end

    add_index :inclamo_comment_threads, [:post_id, :author_id], unique: true
  end
end
