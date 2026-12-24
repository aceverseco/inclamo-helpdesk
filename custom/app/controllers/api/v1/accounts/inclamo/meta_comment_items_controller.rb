# frozen_string_literal: true

# Public actions on one comment of a shopper (capability
# meta-comment-actions): a reply everyone sees, hiding, showing again and
# deleting. Each answers with the thread as it is afterwards.
class Api::V1::Accounts::Inclamo::MetaCommentItemsController < Api::V1::Accounts::BaseController
  include Api::V1::Accounts::Inclamo::MetaThreadAnswers

  STATUSES = {
    not_found: :not_found, comment_deleted: :conflict, already_sending: :conflict, outcome_unknown: :conflict,
    under_hidden: :conflict, answered_meanwhile: :conflict, rate_limited: :bad_gateway, meta_unavailable: :bad_gateway
  }.freeze
  OPERATION_ID = /\A[\w-]{1,100}\z/

  before_action :find_comment

  # POST .../meta/comment-items/:id/replies { operation_id, text, again, seen }
  def reply
    refuse!(:invalid_operation) unless params[:operation_id].to_s.match?(OPERATION_ID)
    text = params[:text] if params[:text].is_a?(String)
    seen = Integer(params[:seen].to_s, 10, exception: false)
    act { |actions| actions.reply(text, params[:operation_id].to_s, again: params[:again].to_s == 'true', seen: seen) }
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

  # The words of a reply stay out of the request log. `text` is too common a
  # name to be hidden in every request of the helpdesk.
  def process_action(*)
    hidden = request.get_header('action_dispatch.parameter_filter')
    request.set_header('action_dispatch.parameter_filter', [*hidden, /\Atext\z/])
    super
  end

  def find_comment
    @comment = ::Inclamo::Meta::CommentThreads.new(Current.account.id, sources).comment(params[:id]) || refuse!(:not_found, :not_found)
  end

  def act
    yield ::Inclamo::Meta::CommentActions.new(@comment, user: Current.user, deadline: deadline)
  rescue ::Inclamo::Meta::CommentActions::Refused => e
    refuse!(e.code, STATUSES.fetch(e.code, :unprocessable_entity))
  end

  # The comment may have found another place meanwhile.
  def thread
    detail(@comment.reload.thread_id)
  end
end
