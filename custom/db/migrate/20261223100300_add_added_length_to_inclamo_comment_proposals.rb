# frozen_string_literal: true

# How much of the platform's limit a private message of the AI agent takes beside
# its words (capability social-comments): the introduction, and a product's title,
# price and address as they were when it was proposed.
class AddAddedLengthToInclamoCommentProposals < ActiveRecord::Migration[7.1]
  def change
    add_column :inclamo_comment_proposals, :added_length, :integer
  end
end
