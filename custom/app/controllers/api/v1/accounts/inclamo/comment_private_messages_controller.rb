# frozen_string_literal: true

# The one private message to a comment, with a product or without (capability
# social-comments). It is written into the Page's Messenger or Instagram inbox.
# Open to whoever may answer the comment.
class Api::V1::Accounts::Inclamo::CommentPrivateMessagesController < Api::V1::Accounts::Inclamo::CommentsController
  # POST .../comments/items/:comment_id/private_message
  # {"private_text": "...", "product_id": "gid://shopify/Product/..."}
  def create
    comment = find_comment!(params[:comment_id])
    # One that is only counted on its post's card has no commenter to write to.
    raise ActiveRecord::RecordNotFound if comment.counted_only?

    action = ::Inclamo::Comments::PrivateMessage.new(comment: comment, user: Current.user)
                                                .perform(text: params[:private_text], product_id: params[:product_id])
    ::Inclamo::Comments::Agent::Turns.taken_by_person!(comment.thread.conversation)
    render json: { comment: ::Inclamo::Comments::Presenter.comment(comment.reload), action: ::Inclamo::Comments::Presenter.action(action) }, status: :created
  end
end
