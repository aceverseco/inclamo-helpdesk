# frozen_string_literal: true

# An action the AI agent proposed for a comment, and what the helpdesk or a
# person made of it (capability social-comments). What was done on the platform
# is in inclamo_comment_actions; a proposal that became an action names it.
class CreateInclamoCommentProposals < ActiveRecord::Migration[7.1]
  # A comment has each action once, unless the earlier try was refused.
  HOLDING = "state <> 'refused'"

  def change
    create_table :inclamo_comment_proposals do |t|
      t.references :account, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :comment_account, null: false, index: false, foreign_key: { to_table: :inclamo_comment_accounts, on_delete: :cascade }
      t.references :comment, null: false, index: false, foreign_key: { to_table: :inclamo_comments, on_delete: :cascade }
      # reply, send_product, private_message, hide, like
      t.string :action, null: false
      t.string :category, null: false
      # BCP 47, the comment's language.
      t.string :language, null: false
      # draft (waits for a person), taken (being carried out), done, refused,
      # failed (a reply the platform did not take), unknown (no answer came),
      # rejected (by a person), withdrawn (its comment is gone or answered)
      t.string :state, null: false
      # Why it was refused, withdrawn or not carried out.
      t.string :reason
      # The agent's text, and the text as it left when a person sent it.
      t.text :proposed_text
      t.text :sent_text
      t.text :introduction
      # How much of the platform's limit a private message takes beside its words:
      # the introduction, and a product's title, price and address as they were
      # when it was proposed.
      t.integer :added_length
      t.boolean :edited, null: false, default: false
      # Of the public text, to find it said again after the text is erased.
      t.string :text_digest
      # The product it offers: Shopify's global ids, and its title as it was read.
      t.string :product_title
      t.string :product_id
      t.string :variant_id
      # When an automatic reply leaves: replies of one account stand apart.
      t.datetime :publish_at
      t.references :decided_by, null: true, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :decided_at
      t.references :comment_action, null: true, foreign_key: { to_table: :inclamo_comment_actions, on_delete: :nullify }
      # The helpdesk's message of a public reply.
      t.references :message, null: true, foreign_key: { on_delete: :nullify }
      # When the platform was found to keep the published reply from the public.
      t.datetime :suppressed_at
      t.timestamps
    end

    add_index :inclamo_comment_proposals, [:comment_id, :action], unique: true, where: HOLDING, name: 'index_inclamo_comment_proposals_once'
    add_index :inclamo_comment_proposals, :comment_id
    add_index :inclamo_comment_proposals, [:account_id, :state, :id]
    add_index :inclamo_comment_proposals, [:comment_account_id, :action, :publish_at], name: 'index_inclamo_comment_proposals_on_pace'
    add_index :inclamo_comment_proposals, [:comment_account_id, :text_digest], where: 'text_digest IS NOT NULL', name: 'index_inclamo_comment_proposals_on_text'
  end
end
