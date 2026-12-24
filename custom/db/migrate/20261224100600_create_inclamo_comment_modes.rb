# frozen_string_literal: true

# What the AI agent may do by itself with the comments of a category
# (capability social-comments). A category without a row has its default
# (Inclamo::CommentMode::DEFAULTS).
class CreateInclamoCommentModes < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_comment_modes do |t|
      t.references :account, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.string :category, null: false
      # auto (by itself), draft, team_only
      t.string :mode, null: false
      # Whether its public replies need no person either.
      t.boolean :automatic_replies, null: false, default: false
      t.references :changed_by, null: true, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :changed_at
      t.timestamps
    end

    add_index :inclamo_comment_modes, [:account_id, :category], unique: true
  end
end
