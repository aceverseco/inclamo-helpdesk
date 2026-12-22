# frozen_string_literal: true

# The card beside a conversation of comments: the post, its product, the
# thread's comments and what may be done with each (capability
# social-comments).
class Api::V1::Accounts::Inclamo::CommentCardsController < Api::V1::Accounts::Inclamo::CommentsController
  # The newest comments of a commenter under one post that the card holds.
  COMMENTS = 100

  # GET .../comments/conversations/:conversation_id/card
  def show
    conversation = Current.account.conversations.find_by!(display_id: params[:conversation_id])
    authorize conversation, :show?
    return refuse(:not_comments, :conflict) unless ::Inclamo::Comments::Mapping.comment_conversation?(conversation)

    thread = ::Inclamo::CommentThread.where(post_id: comment_posts.select(:id)).find_by!(conversation_id: conversation.id)
    render json: {
      post: ::Inclamo::Comments::PostList.one(thread.post), comments: comments_of(thread),
      private_message: private_message_limits(thread.platform_rules)
    }
  end

  private

  def comments_of(thread)
    newest = thread.comments.preload(direct_message: :conversation).order(written_at: :desc, id: :desc).limit(COMMENTS)
    newest.reverse.map do |comment|
      comment.association(:post).target = thread.post
      ::Inclamo::Comments::Presenter.comment(comment)
    end
  end

  def private_message_limits(rules)
    { text_limit: rules.private_text_limit, text_unit: rules.private_text_unit, button: rules.private_button? }
  end
end
