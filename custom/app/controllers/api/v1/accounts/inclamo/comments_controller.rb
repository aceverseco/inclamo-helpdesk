# frozen_string_literal: true

# What the calls of the Comments section share (capability social-comments,
# docs/social-comments.md): the section is there only for an account the
# installation offers it to (404 `comments_off`), a member sees the accounts,
# posts and comments of the inboxes they belong to and an administrator all of
# them, and an action that is not allowed is answered with its code, words for a
# person and, when the platform refused, the platform's reason.
class Api::V1::Accounts::Inclamo::CommentsController < Api::V1::Accounts::BaseController
  before_action :require_comments

  rescue_from ::Inclamo::Comments::NotAllowed do |refused|
    render json: ::Inclamo::Comments.refusal_body(refused), status: refused.http_status
  end

  private

  def require_comments
    refuse(:comments_off, :not_found) unless ::Inclamo::Comments.platforms.any? && ::Inclamo::Comments.listed?(Current.account.id)
  end

  # The accounts of comments the member may see, on the platforms that are on.
  def comment_accounts
    scope = ::Inclamo::CommentAccount.where(account_id: Current.account.id, platform: ::Inclamo::Comments.platforms)
    Current.account_user&.administrator? ? scope : scope.where(inbox_id: Current.user.assigned_inboxes.select(:id))
  end

  def comment_posts
    ::Inclamo::CommentPost.where(comment_account_id: comment_accounts.select(:id))
  end

  # A comment under one of those posts, by our id; 404 for any other.
  def find_comment!(id)
    ::Inclamo::Comment.where(post_id: comment_posts.select(:id)).find(id)
  end

  def refuse(code, status = :unprocessable_entity)
    render json: { error: code.to_s, message: I18n.t("inclamo.comments.errors.#{code}") }, status: status
  end

  # The addresses of the section are drawn before the parts behind them exist.
  def not_built_yet
    refuse(:not_implemented, :not_implemented)
  end
end
