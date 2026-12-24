# frozen_string_literal: true

# The store's switch "AI answers comments" (capability social-comments), one
# row per account that ever touched it. It is on for the agent it was turned on
# with: another agent connected later starts with the comments off.
class CreateInclamoCommentAgents < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_comment_agents do |t|
      t.references :account, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.boolean :enabled, null: false, default: false
      # The bot of the AI connection that had the comments when it was turned on.
      t.references :agent_bot, null: true, foreign_key: { on_delete: :nullify }
      t.references :changed_by, null: true, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :changed_at
      t.timestamps
    end
  end
end
