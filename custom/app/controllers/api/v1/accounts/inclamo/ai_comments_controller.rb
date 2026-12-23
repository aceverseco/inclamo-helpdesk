# frozen_string_literal: true

# The AI agent's calls for the comment it has (docs/ai-connector.md §5.6), with
# the checks of Api::V1::Accounts::Inclamo::AiConversationsController: the
# connected agent's bot token, 401, and a conversation of the connected inboxes,
# 403. A conversation that holds no comments is refused with 409 `not_comment`.
# What becomes of an action is decided by Inclamo::Comments::Agent::Decision.
class Api::V1::Accounts::Inclamo::AiCommentsController < Api::V1::Accounts::Inclamo::AiConversationsController
  skip_before_action :refuse_comment_conversation
  before_action :require_comment_conversation

  rescue_from ::Inclamo::Comments::Agent::NotTaken do |refused|
    render json: { error: refused.code }.merge(refused.extra), status: refused.http_status
  end

  # GET .../comment
  def show
    turn = turns.waiting!(@conversation)
    turn.heard!
    render json: ::Inclamo::Comments::Agent::View.new(turn.comment)
  end

  # POST .../comment/actions
  def act
    # The body's own `action`: in `params` it is the name of this method.
    proposed = ::Inclamo::Comments::Agent::Request.new(request.request_parameters.with_indifferent_access)
    render json: ::Inclamo::Comments::Agent::Decision.new(conversation: @conversation, request: proposed).call
  end

  # POST .../comment/finish {"comment_id": "905"}
  def finish
    raise ::Inclamo::Comments::Agent::NotTaken.invalid_request unless params[:comment_id].to_s.match?(/\A\d{1,18}\z/)

    render json: { status: turns.finish!(@conversation, params[:comment_id]) }
  end

  # PUT .../comment/suggested-product {"product_id": "...", "variant_id": "..."}
  def suggest_product
    post = ::Inclamo::Comments::Mapping.thread_for(@conversation)&.post
    raise ::Inclamo::Comments::Agent::NotTaken.no_comment unless post

    render json: { suggested_product: ::Inclamo::Comments::Agent::Suggestion.suggest!(post, params[:product_id], params[:variant_id]) }
  end

  private

  def turns
    ::Inclamo::Comments::Agent::Turns
  end

  def require_comment_conversation
    refuse(:not_comment, :conflict) unless ::Inclamo::Comments::Mapping.comment_conversation?(@conversation)
  end
end
