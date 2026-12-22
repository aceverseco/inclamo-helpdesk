# frozen_string_literal: true

# What was done with a comment and how it ended (capability social-comments).
# The row is written before the platform is called, so that a call whose answer
# is lost is never repeated blindly. Its id is ours; a product link carries it
# as utm_content.
class CreateInclamoCommentActions < ActiveRecord::Migration[7.1]
  # The outcomes that forbid another private message to the same comment.
  HOLDING = "kind = 'private_message' AND outcome IN ('pending', 'unknown', 'done')"

  def change
    create_table :inclamo_comment_actions do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      t.references :comment, null: false, foreign_key: { to_table: :inclamo_comments, on_delete: :cascade }
      # The person who did it.
      t.references :user, null: true, foreign_key: { on_delete: :nullify }
      # The helpdesk's message that was published or sent.
      t.references :message, null: true, index: false, foreign_key: { on_delete: :nullify }
      # public_reply, private_message, hide, show, like, unlike, delete
      t.string :kind, null: false
      # pending (the call is on its way), done, refused, unknown (no answer came)
      t.string :outcome, null: false, default: 'pending'
      # The published reply's or the sent message's id on the platform.
      t.string :external_id
      # What was published or sent, as it left.
      t.text :content
      # Shopify's global id of the product the message offers.
      t.string :product_id
      # The platform's code and reason when it refused.
      t.string :error_code
      t.string :error_reason
      t.datetime :settled_at
      t.timestamps
    end

    add_index :inclamo_comment_actions, :message_id
    add_index :inclamo_comment_actions, :message_id, unique: true, where: "kind = 'public_reply'", name: 'index_inclamo_comment_actions_on_published_message'
    add_index :inclamo_comment_actions, :comment_id, unique: true, where: HOLDING, name: 'index_inclamo_comment_actions_on_private_message'
    add_index :inclamo_comment_actions, [:account_id, :kind, :external_id]
  end
end
