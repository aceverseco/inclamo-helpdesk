# frozen_string_literal: true

# The AI agent's drafts under the posts a member may see (capability
# social-comments): the list of those that wait, and what a member makes of one.
class Api::V1::Accounts::Inclamo::CommentDraftsController < Api::V1::Accounts::Inclamo::CommentsController
  PAGE = 25

  # GET .../comments/drafts?after=...: the oldest first.
  def index
    waiting = drafts.draft.where('inclamo_comment_proposals.id > ?', params[:after].to_i).order(:id).limit(PAGE + 1).to_a
    page = waiting.first(PAGE)
    render json: { drafts: page.map { |one| present(one) }, page: { has_more: waiting.size > PAGE, cursor: (page.last.id.to_s if waiting.size > PAGE) } }
  end

  # POST .../comments/drafts/:id/send {"text": "..."}: without a text it goes as it is.
  def send_out
    text = params[:text]
    return refuse(:text_missing) unless text.nil? || text.is_a?(String)

    render json: present(decision.send_out!(text))
  end

  # POST .../comments/drafts/:id/reject
  def reject
    render json: present(decision.reject!)
  end

  private

  def drafts
    ::Inclamo::CommentProposal.joins(:comment).where(inclamo_comments: { post_id: comment_posts.select(:id) })
                              .preload(:decided_by, comment: [:post, { thread: :conversation }])
  end

  def decision
    ::Inclamo::Comments::Agent::Drafts.new(drafts.readonly(false).find(params[:id]), Current.user)
  end

  def present(proposal)
    ::Inclamo::Comments::Agent::Overview.proposal(proposal)
  end
end
