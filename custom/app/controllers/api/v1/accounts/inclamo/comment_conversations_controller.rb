# frozen_string_literal: true

# The commenters' conversations under one post (capability social-comments).
class Api::V1::Accounts::Inclamo::CommentConversationsController < Api::V1::Accounts::Inclamo::CommentsController
  # GET .../comments/posts/:post_id/conversations: all, or with
  # `filter=hidden` those with a hidden comment.
  def index
    post = comment_posts.find(params[:post_id])
    render json: ::Inclamo::Comments::ConversationList.new(post, filter: params[:filter]).page(after: params[:after])
  end
end
