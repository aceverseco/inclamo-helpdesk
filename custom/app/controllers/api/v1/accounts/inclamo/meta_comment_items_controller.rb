# frozen_string_literal: true

# Public actions on one comment of a shopper (capability
# meta-comment-actions): a reply everyone sees, hiding, showing again and
# deleting. Each answers with the thread as it is afterwards.
class Api::V1::Accounts::Inclamo::MetaCommentItemsController < Api::V1::Accounts::BaseController
  include Api::V1::Accounts::Inclamo::MetaThreadAnswers
  include Api::V1::Accounts::Inclamo::MetaPublicReplies

  before_action :find_comment

  # POST .../meta/comment-items/:id/replies { operation_id, text, again, seen }
  def reply
    seen = Integer(params[:seen].to_s, 10, exception: false)
    act { |actions| actions.reply(text, operation_id, again: params[:again].to_s == 'true', seen: seen) }
    render json: { thread: thread }, status: :created
  end

  # POST .../meta/comment-items/:id/hide
  def hide
    act(&:hide)
    render json: { thread: thread }
  end

  # POST .../meta/comment-items/:id/show
  def unhide
    act(&:show)
    render json: { thread: thread }
  end

  # DELETE .../meta/comment-items/:id
  def destroy
    act(&:delete)
    render json: { thread: thread }
  end

  private

  def find_comment
    @comment = ::Inclamo::Meta::CommentThreads.new(Current.account.id, sources).comment(params[:id]) || refuse!(:not_found, :not_found)
  end

  def act
    answer_refused_actions { yield ::Inclamo::Meta::CommentActions.new(@comment, user: Current.user, deadline: deadline) }
  end

  # The comment may have found another place meanwhile.
  def thread
    detail(@comment.reload.thread_id)
  end
end
