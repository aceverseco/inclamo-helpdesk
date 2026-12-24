# frozen_string_literal: true

# The store's product of a post: the search in the store's catalogue, and the
# choice a person confirms once (capability social-comments). The choice is the
# publication's (Inclamo::MetaPostBinding), so the page of published posts shows
# the same one, and is changed as it is there: over the revision the person saw.
class Api::V1::Accounts::Inclamo::CommentProductsController < Api::V1::Accounts::Inclamo::CommentsController
  include Api::V1::Accounts::Inclamo::MetaAnswers
  include Api::V1::Accounts::Inclamo::StoreAnswers
  include Api::V1::Accounts::Inclamo::BindingAnswers

  around_action :answer_conflict, only: [:update, :destroy]

  # GET .../comments/products?query=&after=, for a member of a comments inbox.
  def index
    raise ActiveRecord::RecordNotFound unless comment_accounts.exists?

    answer_from_catalogue do |catalogue|
      ::Inclamo::Shopify::ProductSearch.new(catalogue.connection).call(params[:query], after: params[:after])
    end
  end

  # PUT .../comments/posts/:post_id/product {"product_id": "gid://shopify/Product/...", "revision": 0}
  def update
    gid = product_gid(params[:product_id])
    # Already so: the store is not asked about a product nobody changes.
    return render json: ::Inclamo::Comments::PostList.one(post) if editor.seen!(revision)&.product_gid == gid

    answer_from_catalogue do |catalogue|
      refuse_unless_offered(gid, catalogue)
      write(product_gid: gid)
    end
  end

  # DELETE .../comments/posts/:post_id/product?revision=
  def destroy
    render json: write
  end

  private

  def post
    @post ||= comment_posts.find(params[:post_id])
  end

  # The member may have lost the inbox while the store was asked.
  def write(**choice)
    ApplicationRecord.uncached { comment_posts.find(post.id) }
    editor.write!(revision: revision, choice: choice)
    ::Inclamo::Comments::PostList.one(post.reload)
  end

  def editor
    @editor ||= ::Inclamo::Meta::BindingEditor.new(account_id: Current.account.id, place: post.place, user: Current.user)
  end
end
