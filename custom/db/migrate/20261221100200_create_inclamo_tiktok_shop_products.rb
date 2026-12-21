# frozen_string_literal: true

# A connected shop's TikTok listing, one row per SKU (capability
# tiktok-shop-channel): what the team's product picker and the AI agent may
# send as a product card, and the ids that tie a TikTok SKU to the store's own
# (TikTok's external SKU id, then the seller SKU, then the barcode). Prices
# and stock are TikTok's, as TikTok states them.
class CreateInclamoTiktokShopProducts < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_tiktok_shop_products do |t|
      t.references :connection, null: false, foreign_key: { to_table: :inclamo_tiktok_shop_connections, on_delete: :cascade }
      t.string :product_id, null: false
      t.string :sku_id, null: false
      t.string :external_sku_id
      t.string :seller_sku
      t.string :barcode
      t.string :title
      # As TikTok writes it, a decimal string; never rounded here.
      t.string :price_amount
      t.string :price_currency
      t.integer :stock
      # TikTok's product status, for example ACTIVATE (live) or SELLER_DEACTIVATED.
      t.string :status
      t.datetime :synced_at
      t.timestamps
    end

    add_index :inclamo_tiktok_shop_products, [:connection_id, :sku_id], unique: true
    add_index :inclamo_tiktok_shop_products, [:connection_id, :product_id]
    add_index :inclamo_tiktok_shop_products, [:connection_id, :external_sku_id]
    add_index :inclamo_tiktok_shop_products, [:connection_id, :seller_sku]
  end
end
