# frozen_string_literal: true

# A Facebook Page or an Instagram account whose comments the helpdesk receives
# (capability social-comments). A helpdesk account has one row for each; when
# several connected the same one, only the row that is confirmed receives its
# comments, and there is one such row in the whole installation.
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
      # When the platform confirmed that the connected token is this Page's own:
      # its id is public, and anybody may name it.
      t.datetime :confirmed_at
      # The store's own switch for this account.
      t.boolean :enabled, null: false, default: true
      # Where the AI agent's public reply sends a buyer to on a platform without
      # private messages: basket, shop, or empty until the store said it.
      t.string :where_to_buy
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

    add_index :inclamo_comment_accounts, [:platform, :external_id], unique: true, where: 'confirmed_at IS NOT NULL',
                                                                    name: 'index_inclamo_comment_accounts_on_confirmed'
    add_index :inclamo_comment_accounts, [:account_id, :platform, :external_id], unique: true, name: 'index_inclamo_comment_accounts_on_account_and_id'
  end
end
