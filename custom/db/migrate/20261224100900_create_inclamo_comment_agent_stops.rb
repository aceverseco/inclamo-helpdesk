# frozen_string_literal: true

# Why the AI agent did not take comments, or did not answer them in public, for
# a time (capability social-comments): a ceiling of turns, a limit of replies,
# or a platform that objected. What the section shows the store.
class CreateInclamoCommentAgentStops < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_comment_agent_stops do |t|
      t.references :account, null: false, index: false, foreign_key: { on_delete: :cascade }
      # Empty for a ceiling, which counts all of the store's comments.
      t.references :comment_account, null: true, foreign_key: { to_table: :inclamo_comment_accounts, on_delete: :cascade }
      t.references :post, null: true, foreign_key: { to_table: :inclamo_comment_posts, on_delete: :cascade }
      # turns_hour, turns_day, replies_post, replies_account, platform_blocked, platform_suppressed
      t.string :kind, null: false
      t.datetime :started_at, null: false
      t.datetime :ends_at, null: false
      # The comments that went to the team because of it.
      t.integer :comments_count, null: false, default: 0
      t.references :lifted_by, null: true, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :lifted_at
      t.timestamps
    end

    add_index :inclamo_comment_agent_stops, [:account_id, :ends_at]
  end
end
