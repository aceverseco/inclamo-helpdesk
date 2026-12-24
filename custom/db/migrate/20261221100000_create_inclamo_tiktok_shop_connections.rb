# frozen_string_literal: true

# A TikTok Shop an account connected for its buyer chat (capability
# tiktok-shop-channel). One row per account and shop; the row is kept after a
# disconnection and reused when the same account connects the shop again. A
# shop is connected to at most one account of the installation at a time: the
# partial unique index on shop_id holds that, whatever the application does.
class CreateInclamoTiktokShopConnections < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_tiktok_shop_connections do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      # The API inbox that carries the shop's conversations; empty until it is
      # made, and again once it is deleted.
      t.references :inbox, null: true, foreign_key: { on_delete: :nullify }, index: { unique: true }
      t.string :shop_id, null: false
      t.string :shop_cipher
      t.string :shop_name
      t.string :shop_region
      t.string :seller_base_region
      # Encrypted by the model (Active Record encryption); never plain text.
      t.text :access_token
      t.datetime :access_token_expires_at
      t.text :refresh_token
      t.datetime :refresh_token_expires_at
      t.jsonb :granted_scopes, null: false, default: []
      # connected, expired, revoked, disconnected
      t.string :status, null: false, default: 'connected'
      # Why the connection stopped or the last call failed: a short code, never a body or a token.
      t.string :last_error
      t.datetime :connected_at
      t.datetime :disconnected_at
      t.timestamps
    end

    add_index :inclamo_tiktok_shop_connections, [:account_id, :shop_id], unique: true
    add_index :inclamo_tiktok_shop_connections, :shop_id, unique: true, where: "status = 'connected'",
                                                          name: 'index_inclamo_tiktok_shop_connections_on_connected_shop'
  end
end
