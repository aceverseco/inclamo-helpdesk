# frozen_string_literal: true

# What the AI agent has decided about a shopper's comments
# (docs/ai-connector.md §5.6), as an answer to a turn the helpdesk gave it
# (§1.7).
#
# Only the agent bot of the account's connection may call it, with its token.
# Chatwoot's list of what a bot may call does not name this endpoint; the check
# below replaces it. A turn of another account is not there.
class Api::V1::Accounts::Inclamo::AiCommentTurnsController < Api::V1::Accounts::BaseController
  STATUSES = { turn_not_open: :conflict }.freeze

  skip_before_action :validate_bot_access_token!
  before_action :require_connected_bot
  before_action :find_turn

  # POST .../inclamo/comment-turns/:turn_id/decision
  def decide
    state = ::Inclamo::Meta::CommentDecision.new(@turn, request.request_parameters).call
    render json: { state: state }, status: :created
  rescue ::Inclamo::Meta::CommentDecision::Refused => e
    refuse(e.code, STATUSES.fetch(e.code, :unprocessable_entity), { reason: e.reason }.compact)
  end

  private

  # The words of a reply stay out of the request log, as those that a person
  # writes do (MetaPublicReplies).
  def process_action(*)
    hidden = request.get_header('action_dispatch.parameter_filter')
    request.set_header('action_dispatch.parameter_filter', [*hidden, /\Atext\z/])
    super
  end

  def require_connected_bot
    bot = @resource if authenticate_by_access_token? && @resource.is_a?(AgentBot)
    return if bot && ::Inclamo::AiConnection.active_for(Current.account.id)&.agent_bot?(bot)

    refuse(:unauthorized, :unauthorized)
  end

  def find_turn
    offered = ::Inclamo::Meta::Comments.offered_to?(Current.account.id)
    @turn = ::Inclamo::MetaCommentTurn.of_account(Current.account.id).find_by(uuid: params[:turn_id]) if offered
    render json: { error: 'not_found', message: I18n.t('inclamo.ai_agent.errors.turn_not_found') }, status: :not_found unless @turn
  end

  def refuse(code, http_status, extra = {})
    render json: { error: code, message: I18n.t("inclamo.ai_agent.errors.#{code}") }.merge(extra), status: http_status
  end
end
