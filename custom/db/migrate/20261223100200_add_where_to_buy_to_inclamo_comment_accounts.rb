# frozen_string_literal: true

# Where a public reply of the AI agent sends a buyer to on a platform without
# private messages (capability social-comments): basket, shop, or empty until the
# store said it.
class AddWhereToBuyToInclamoCommentAccounts < ActiveRecord::Migration[7.1]
  def change
    add_column :inclamo_comment_accounts, :where_to_buy, :string
  end
end
