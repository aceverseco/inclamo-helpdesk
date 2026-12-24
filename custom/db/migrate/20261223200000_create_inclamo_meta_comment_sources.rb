# frozen_string_literal: true

# The comments an administrator set up (capability meta-comment-access), one
# row for a Facebook Page or an Instagram account within an account. The row
# belongs to the inbox of the Page and goes with it: comments never start by
# themselves when the Page is connected again.
class CreateInclamoMetaCommentSources < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_meta_comment_sources do |t|
      # Covered by the unique index below.
      t.references :account, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :inbox, null: false, foreign_key: { on_delete: :cascade }
      t.string :network, null: false
      # Meta's id of the Page or of the Instagram account.
      t.string :source_id, null: false
      # What happens to each kind of comment, as the administrator confirmed it.
      t.jsonb :modes, null: false
      # Nothing older is ever taken in. Written once, by the server.
      t.datetime :activated_at, null: false
      t.references :activated_by, null: true, foreign_key: { to_table: :users, on_delete: :nullify }
      # What Meta said last of the Page's subscription.
      t.string :subscription_status, null: false, default: 'pending'
      t.string :subscription_problem
      t.datetime :subscription_checked_at
      t.timestamps
    end

    add_index :inclamo_meta_comment_sources, [:account_id, :network, :source_id], unique: true, name: 'index_inclamo_meta_comment_sources_source'
    add_check_constraint :inclamo_meta_comment_sources, "network IN ('facebook', 'instagram')", name: 'inclamo_meta_comment_sources_network'
    add_check_constraint :inclamo_meta_comment_sources, "subscription_status IN ('pending', 'active', 'failed')",
                         name: 'inclamo_meta_comment_sources_subscription_status'
  end
end
