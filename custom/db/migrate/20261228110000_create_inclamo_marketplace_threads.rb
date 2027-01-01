# frozen_string_literal: true

# A dialog of a connected shop on its marketplace, and the conversation that
# holds it here (capability marketplace-inbound). `seen_marker` is what the
# platform last showed of the dialog and `read_marker` what of it is filed: a
# dialog whose two markers differ is waiting to be read, whatever happened to
# whoever saw it. No text, name or phone is kept here.
class CreateInclamoMarketplaceThreads < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_marketplace_threads do |t|
      t.references :connection, null: false, foreign_key: { to_table: :inclamo_marketplace_connections, on_delete: :cascade }, index: false
      # Empty until a message opens the conversation, and again once it is deleted.
      t.references :conversation, null: true, foreign_key: { on_delete: :nullify }, index: { unique: true }
      # The site, where a platform has several.
      t.string :site, null: false, default: ''
      # chat, order_comments, support, question, review
      t.string :kind, null: false
      # The platform's own name of the dialog.
      t.string :external_id, null: false
      # The platform's number of whoever writes to the shop.
      t.string :buyer_id
      # What the dialog is about: order, product, advert, ticket.
      t.string :subject_type
      t.string :subject_id
      t.string :subject_title
      t.string :subject_url
      t.string :seen_marker
      t.string :read_marker
      t.datetime :last_message_at
      # The platform takes no more messages in it.
      t.boolean :closed, null: false, default: false
      # Its conversation has begun, and Chatwoot has not told anybody yet.
      t.boolean :untold, null: false, default: false
      # Failed readings in a row, and when the next one may be tried.
      t.integer :failures, null: false, default: 0
      t.datetime :read_after
      t.timestamps
    end

    add_index :inclamo_marketplace_threads, [:connection_id, :site, :kind, :external_id], unique: true,
                                                                                          name: 'index_inclamo_marketplace_threads_on_dialog'
    add_index :inclamo_marketplace_threads, :connection_id, where: 'seen_marker IS DISTINCT FROM read_marker',
                                                            name: 'index_inclamo_marketplace_threads_waiting'
  end
end
