# frozen_string_literal: true

# A Facebook Page or an Instagram account whose comments the helpdesk receives
# (capability social-comments). One row per platform and account of that
# platform in the whole installation, whatever helpdesk account it belongs to.
# Meta's tokens are not here: they stay in Chatwoot's Facebook Page channel,
# which the direct inbox carries.
class CreateInclamoCommentAccounts < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_comment_accounts do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      # The API inbox that carries the comments; empty until it is made, and
      # again once it is deleted.
      t.references :inbox, null: true, foreign_key: { on_delete: :nullify }, index: { unique: true }
      # The Page's inbox: Messenger's and Instagram's direct messages, and the token.
      t.references :direct_inbox, null: true, foreign_key: { to_table: :inboxes, on_delete: :nullify }
      # facebook, instagram
      t.string :platform, null: false
      # The Page's id, or the id of the Instagram professional account.
      t.string :external_id, null: false
      t.string :name
      # The store's own switch for this account.
      t.boolean :enabled, null: false, default: true
      # Only a comment written after this moment opens a conversation.
      t.datetime :started_at
      # Why nothing is received although the switch is on: a short code.
      t.string :stopped_reason
      t.datetime :stopped_at

      # The Page's subscription to comments: empty (not asked yet), subscribed, refused.
      t.string :subscription
      t.string :subscription_error
      t.datetime :subscription_checked_at

      # Reading by polls: the last complete run, and the failures in a row since.
      t.datetime :posts_read_at
      t.datetime :comments_read_at
      t.integer :read_failures, null: false, default: 0
      t.datetime :read_failing_since
      t.string :read_error

      # Comment events that came while the platform was switched off.
      t.integer :dropped_events, null: false, default: 0
      t.datetime :last_dropped_at
      t.timestamps
    end

    add_index :inclamo_comment_accounts, [:platform, :external_id], unique: true
  end
end
