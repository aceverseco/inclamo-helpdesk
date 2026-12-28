# frozen_string_literal: true

# What a member does with a public reply the AI has drafted (capability
# meta-comment-drafts): publishes or rejects it. Each answers with the thread
# as it is afterwards.
class Api::V1::Accounts::Inclamo::MetaCommentTurnsController < Api::V1::Accounts::BaseController
  include Api::V1::Accounts::Inclamo::MetaThreadAnswers
  include Api::V1::Accounts::Inclamo::MetaPublicReplies

  before_action :find_turn

  # POST .../meta/comment-turns/:id/approve { operation_id, text }
  def approve
    operation = operation_id
    act { |drafts| drafts.approve(text, operation) }
  end

  # POST .../meta/comment-turns/:id/reject
  def reject
    act(&:reject)
  end

  private

  def find_turn
    @turn = ::Inclamo::Meta::CommentThreads.new(Current.account.id, sources).turn(params[:id]) || refuse!(:not_found, :not_found)
    @comment = @turn.comment
  end

  def act
    answer_refused_actions { yield ::Inclamo::Meta::CommentDrafts.new(@turn, user: Current.user, deadline: deadline) }
    # The comment may have found another place meanwhile.
    render json: { thread: detail(@comment.reload.thread_id) }
  end
end
