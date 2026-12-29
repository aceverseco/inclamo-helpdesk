# frozen_string_literal: true

# What everybody reads on a marketplace: a buyer's question or review, what
# others wrote under it and what the shop answered (capability
# rozetka-questions-and-reviews). The question or review itself is a row of
# inclamo_marketplace_threads, of the kind `question` or `review`, which never
# gets a conversation; its texts are kept here, because no conversation holds
# them. No row names an account, a contact or a conversation: all of them go
# with the shop's connection.
class CreateInclamoMarketplacePublicTexts < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_marketplace_public_texts do |t|
      t.references :thread, null: false, foreign_key: { to_table: :inclamo_marketplace_threads, on_delete: :cascade }
      # The platform's name of the text; empty while an answer of ours has none.
      t.string :external_id
      # buyer, shop
      t.string :author, null: false
      # As the platform shows a buyer; empty for the shop.
      t.string :author_name
      # Whoever of the team wrote the answer here.
      t.references :user, foreign_key: { on_delete: :nullify }
      t.text :text
      # What a review has beside its text: the mark, the votes, the advantages
      # and shortcomings, and how many pictures.
      t.jsonb :details, null: false, default: {}
      # sending, unknown, in_review, published, blocked, refused
      t.string :state, null: false
      # Why it was blocked or refused, or what is known of one in review.
      t.string :reason
      # The browser's name for one press of the button.
      t.string :operation_id
      t.datetime :written_at, null: false
      # When to look at an answer again, and how often that was done.
      t.datetime :check_at
      t.integer :checks, null: false, default: 0
      # The author was erased: the row keeps the platform's name of the text, so
      # that a later reading does not bring it back.
      t.datetime :erased_at
      t.timestamps
    end

    add_index :inclamo_marketplace_public_texts, [:thread_id, :external_id], unique: true, where: 'external_id IS NOT NULL',
                                                                             name: 'index_inclamo_marketplace_public_texts_on_text'
    add_index :inclamo_marketplace_public_texts, [:thread_id, :operation_id], unique: true, where: 'operation_id IS NOT NULL',
                                                                              name: 'index_inclamo_marketplace_public_texts_on_operation'
    add_index :inclamo_marketplace_public_texts, :check_at, where: 'check_at IS NOT NULL'
  end
end
