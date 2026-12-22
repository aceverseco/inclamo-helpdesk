# frozen_string_literal: true

# What a team member does with one comment on the platform: hide it and show it
# again, like it and take the like back, delete it (capability
# social-comments). The public reply is Chatwoot's own message in the
# conversation, and its Retry is Chatwoot's too.
class Api::V1::Accounts::Inclamo::CommentActionsController < Api::V1::Accounts::Inclamo::CommentsController
  # POST .../comments/items/:comment_id/hide
  def hide
    not_built_yet
  end

  # DELETE .../comments/items/:comment_id/hide
  def show_again
    not_built_yet
  end

  # POST .../comments/items/:comment_id/like
  def like
    not_built_yet
  end

  # DELETE .../comments/items/:comment_id/like
  def unlike
    not_built_yet
  end

  # DELETE .../comments/items/:comment_id
  def destroy
    not_built_yet
  end
end
