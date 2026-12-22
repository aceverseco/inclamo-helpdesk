# frozen_string_literal: true

# One comment given to the AI agent, or passed over to the team instead of it
# (capability social-comments). What the ceilings of turns are counted by, and
# what tells whether a comment still waits for the agent.
class CreateInclamoCommentTurns < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_comment_turns do |t|
      t.references :account, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :comment, null: false, index: { unique: true }, foreign_key: { to_table: :inclamo_comments, on_delete: :cascade }
      # open (the agent has it), finished, passed (to the team, without a turn)
      t.string :state, null: false
      # Why it was passed, or how the conversation stood when it finished.
      t.string :result
      t.datetime :begun_at, null: false
      # A turn not finished by then is settled by the helpdesk.
      t.datetime :due_at
      t.datetime :finished_at
      t.timestamps
    end

    add_index :inclamo_comment_turns, [:account_id, :begun_at]
    add_index :inclamo_comment_turns, :due_at, where: "state = 'open'", name: 'index_inclamo_comment_turns_on_open'
  end
end
