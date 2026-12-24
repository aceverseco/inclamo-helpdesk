# frozen_string_literal: true

# What a team member does with one comment on the platform: hide it and show it
# again, like it and take the like back, delete it (capability
# social-comments). The public reply is Chatwoot's own message in the
# conversation, and its Retry is Chatwoot's too.
#
# Open to the members of the comments inbox and to administrators; the action's
# row keeps who did it.
class Api::V1::Accounts::Inclamo::CommentActionsController < Api::V1::Accounts::Inclamo::CommentsController
  # POST .../comments/items/:comment_id/hide
  def hide
    perform('hide')
  end

  # DELETE .../comments/items/:comment_id/hide
  def show_again
    perform('show')
  end

  # POST .../comments/items/:comment_id/like
  def like
    perform('like')
  end

  # DELETE .../comments/items/:comment_id/like
  def unlike
    perform('unlike')
  end

  # DELETE .../comments/items/:comment_id
  def destroy
    perform('delete')
  end

  private

  def perform(kind)
    comment = find_comment!(params[:comment_id])
    # One that is only counted on its post's card is in no conversation.
    raise ActiveRecord::RecordNotFound if comment.counted_only?

    action = ::Inclamo::Comments::Moderation.new(comment: comment, user: Current.user).perform(kind)
    render json: { comment: ::Inclamo::Comments::Presenter.comment(comment.reload), action: ::Inclamo::Comments::Presenter.action(action) }
  end
end
