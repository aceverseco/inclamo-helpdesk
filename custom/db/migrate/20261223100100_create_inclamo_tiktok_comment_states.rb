# frozen_string_literal: true

# What TikTok's events said last about who sees a comment (capability
# social-comments): events come again and out of order, and a reply of the
# store that never becomes public was suppressed. TikTok's ids, states and
# times only; the rows go with the account of comments, and after a month.
class CreateInclamoTiktokCommentStates < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_tiktok_comment_states do |t|
      t.references :comment_account, null: false, foreign_key: { to_table: :inclamo_comment_accounts, on_delete: :cascade }
      t.string :external_id, null: false
      # public, friends_only, hidden, deleted; empty while no event came.
      t.string :state
      # TikTok's time of the event the state is from.
      t.datetime :changed_at
      # The first event that made it public, or the reading that did in its place, and
      # when a reply of the store was found suppressed: the first one empties the second.
      t.datetime :public_at
      t.datetime :suppressed_at
      t.timestamps
    end

    add_index :inclamo_tiktok_comment_states, :external_id, unique: true
    add_index :inclamo_tiktok_comment_states, :updated_at
    add_index :inclamo_tiktok_comment_states, :suppressed_at, where: 'suppressed_at IS NOT NULL'
  end
end
