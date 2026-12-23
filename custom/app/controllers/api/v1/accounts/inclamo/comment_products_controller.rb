# frozen_string_literal: true

# The store's product of a post: the search in the store's catalogue, and the
# choice a person confirms once (capability social-comments).
class Api::V1::Accounts::Inclamo::CommentProductsController < Api::V1::Accounts::Inclamo::CommentsController
  # GET .../comments/products?query=&after=, for a member of a comments inbox.
  def index
    raise ActiveRecord::RecordNotFound unless comment_accounts.exists?

    render json: catalogue.search(params[:query], after: params[:after])
  end

  # PUT .../comments/posts/:post_id/product {"product_id": "gid://shopify/Product/..."}
  def update
    post = comment_posts.find(params[:post_id])
    product = catalogue.product(params[:product_id])
    chosen = { id: product[:id], title: product[:title], url: product[:online_store_url], image_url: product[:image_url] }
    post.confirm_product!(chosen, user: Current.user)
    render json: ::Inclamo::Comments::PostList.one(post)
  end

  # DELETE .../comments/posts/:post_id/product
  def destroy
    post = comment_posts.find(params[:post_id])
    post.forget_product!
    render json: ::Inclamo::Comments::PostList.one(post)
  end

  private

  def catalogue
    ::Inclamo::Comments::Catalogue.new(Current.account)
  end
end
