# frozen_string_literal: true

# The store's product of a post: the search in the store's catalogue, and the
# choice a person confirms once (capability social-comments).
class Api::V1::Accounts::Inclamo::CommentProductsController < Api::V1::Accounts::Inclamo::CommentsController
  # GET .../comments/products?query=
  def index
    not_built_yet
  end

  # PUT .../comments/posts/:post_id/product {"product_id": "gid://shopify/Product/..."}
  def update
    not_built_yet
  end

  # DELETE .../comments/posts/:post_id/product
  def destroy
    not_built_yet
  end
end
