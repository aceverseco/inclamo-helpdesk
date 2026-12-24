# frozen_string_literal: true

# A post, a video or an ad with comments (capability social-comments), and the
# store's product a person confirmed for it. The product is copied as it was
# when it was confirmed, for the post's card; its price and stock are always
# read from the store.
class CreateInclamoCommentPosts < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_comment_posts do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      t.references :comment_account, null: false, index: false, foreign_key: { to_table: :inclamo_comment_accounts, on_delete: :cascade }
      t.string :external_id, null: false
      # An ad that was never published as a post.
      t.boolean :ad, null: false, default: false
      t.text :caption
      # The platform's word for what it is: a photo, a video, a reel.
      t.string :media_type
      t.text :permalink
      # An address of the platform's own that runs out; read again with the post.
      t.text :preview_url
      t.datetime :posted_at
      # The newest of its publication and its comments: what the polls go by.
      t.datetime :active_at
      t.datetime :comments_read_at

      # Shopify's global product id, and the product as it was confirmed.
      t.string :product_id
      t.string :product_title
      t.text :product_url
      t.text :product_image_url
      t.references :product_confirmed_by, null: true, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :product_confirmed_at
      # The product the AI agent suggests: shown to the team to confirm, never
      # offered to a commenter before that.
      t.string :suggested_product_id
      t.string :suggested_variant_id
      t.string :suggested_product_title
      t.datetime :suggested_product_at
      t.timestamps
    end

    add_index :inclamo_comment_posts, [:comment_account_id, :external_id], unique: true
    add_index :inclamo_comment_posts, [:comment_account_id, :active_at]
  end
end
