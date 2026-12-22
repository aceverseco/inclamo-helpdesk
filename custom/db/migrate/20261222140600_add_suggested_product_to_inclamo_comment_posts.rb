# frozen_string_literal: true

# The product the AI agent suggests for a post (capability social-comments):
# shown to the team to confirm, never offered to a commenter before that.
class AddSuggestedProductToInclamoCommentPosts < ActiveRecord::Migration[7.1]
  def change
    change_table :inclamo_comment_posts, bulk: true do |t|
      t.string :suggested_product_id
      t.string :suggested_variant_id
      t.string :suggested_product_title
      t.datetime :suggested_product_at
    end
  end
end
