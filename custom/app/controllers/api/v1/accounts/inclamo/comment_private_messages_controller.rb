# frozen_string_literal: true

# The one private message to a comment, with a product or without (capability
# social-comments). It is written into the Page's Messenger or Instagram inbox.
class Api::V1::Accounts::Inclamo::CommentPrivateMessagesController < Api::V1::Accounts::Inclamo::CommentsController
  # POST .../comments/items/:comment_id/private_message
  # {"private_text": "...", "product_id": "gid://shopify/Product/..."}
  def create
    not_built_yet
  end
end
