# frozen_string_literal: true

# The AI agent in the store's comments (capability social-comments): the switch
# "AI answers comments", what it may do by itself in each category, and why it
# stands still. Every member may read; only administrators change.
class Api::V1::Accounts::Inclamo::CommentAgentsController < Api::V1::Accounts::Inclamo::CommentsController
  include ::Inclamo::RequireAdministrator

  before_action -> { refuse_unless_administrator('inclamo.comments.errors.agent_forbidden') }, except: %i[show conversation]

  # GET .../comments/agent
  def show
    render json: overview.settings(Current.account)
  end

  # PUT .../comments/agent {"enabled": true}
  def update
    return refuse(:switch_missing) unless [true, false].include?(params[:enabled])

    switch = ::Inclamo::Comments::Agent::Switch.new(Current.account, Current.user)
    params[:enabled] ? switch.turn_on! : switch.turn_off!
    show
  end

  # PUT .../comments/agent/modes/:category {"mode": "draft", "automatic_replies": true}
  def mode
    automatic = params[:automatic_replies]
    return refuse(:unknown_mode) unless [nil, true, false].include?(automatic) && (params[:mode].present? || !automatic.nil?)

    ::Inclamo::Comments::Agent::Modes.change!(Current.account, params[:category], user: Current.user, mode: params[:mode].presence, automatic_replies: automatic)
    show
  end

  # POST .../comments/agent/stops/:id/lift
  def lift
    stop = ::Inclamo::CommentAgentStop.where(account_id: Current.account.id).find(params[:id])
    ::Inclamo::Comments::Agent::Stops.lift!(stop, Current.user)
    show
  end

  # GET .../comments/conversations/:conversation_id/agent
  def conversation
    found = Current.account.conversations.find_by!(display_id: params[:conversation_id])
    authorize found, :show?
    return refuse(:not_comments, :conflict) unless ::Inclamo::Comments::Mapping.comment_conversation?(found)

    render json: overview.conversation(::Inclamo::CommentThread.where(post_id: comment_posts.select(:id)).find_by!(conversation_id: found.id))
  end

  private

  def overview
    ::Inclamo::Comments::Agent::Overview
  end
end
