# frozen_string_literal: true

# The posts, videos and ads with comments, with their counters (capability
# social-comments).
class Api::V1::Accounts::Inclamo::CommentPostsController < Api::V1::Accounts::Inclamo::CommentsController
  # GET .../comments/posts?comment_account_id=&platform=&after=
  def index
    accounts = comment_accounts
    accounts = accounts.where(id: params[:comment_account_id]) if params[:comment_account_id].present?
    accounts = accounts.where(platform: params[:platform].to_s) if params[:platform].present?
    posts = comment_posts.where(comment_account_id: accounts.select(:id))
    render json: ::Inclamo::Comments::PostList.page(posts, after: params[:after])
  end

  # GET .../comments/posts/:id
  def show
    render json: ::Inclamo::Comments::PostList.one(comment_posts.find(params[:id]))
  end

  # GET .../comments/waiting: how many conversations of comments wait for a
  # person, for the menu.
  def waiting
    render json: { waiting: Current.account.conversations.open.where(inbox_id: comment_accounts.select(:inbox_id)).count }
  end
end
