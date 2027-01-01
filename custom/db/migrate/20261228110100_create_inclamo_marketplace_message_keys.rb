# frozen_string_literal: true

# One message of a marketplace dialog that is filed here, was passed over, or
# left from here (capability marketplace-inbound). The unique index on the
# dialog and the platform's id is what keeps a message from being filed twice,
# however the readings overlap. Keys live as long as the shop's connection:
# without its key an old message would be filed again. No text is kept here.
class CreateInclamoMarketplaceMessageKeys < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_marketplace_message_keys do |t|
      t.references :thread, null: false, foreign_key: { to_table: :inclamo_marketplace_threads, on_delete: :cascade }
      # The platform's id; empty while it is not known, or where it gives none.
      t.string :external_id
      # received, skipped, pending (a reply on its way), sent
      t.string :kind, null: false
      # Chatwoot's message, and which part of it, where a reply leaves in several.
      t.bigint :chatwoot_message_id
      t.integer :part
      # What a reply of ours is known by when it is read back: a digest.
      t.string :fingerprint
      # What the platform says of a reply it took: waiting, passed, blocked.
      t.string :delivery
      # Why it was blocked or passed over.
      t.string :reason
      # The message is saved, and Chatwoot has not told anybody of it yet.
      t.boolean :untold, null: false, default: false
      # When to look at the reply again, and how often that was done.
      t.datetime :check_at
      t.integer :checks, null: false, default: 0
      # How often the message was tried.
      t.integer :attempts, null: false, default: 0
      # The platform's time of the last correction that is shown here.
      t.datetime :edited_at
      t.timestamps
    end

    add_index :inclamo_marketplace_message_keys, [:thread_id, :external_id], unique: true, where: 'external_id IS NOT NULL',
                                                                             name: 'index_inclamo_marketplace_message_keys_on_message'
    add_index :inclamo_marketplace_message_keys, [:chatwoot_message_id, :part], unique: true, where: 'part IS NOT NULL',
                                                                                name: 'index_inclamo_marketplace_message_keys_on_part'
    add_index :inclamo_marketplace_message_keys, :check_at, where: 'check_at IS NOT NULL'
    # The settings page looks for these in every dialog of a shop.
    add_index :inclamo_marketplace_message_keys, :thread_id, where: "kind = 'skipped' AND reason = 'passed_over'",
                                                             name: 'index_inclamo_marketplace_message_keys_passed_over'
  end
end
