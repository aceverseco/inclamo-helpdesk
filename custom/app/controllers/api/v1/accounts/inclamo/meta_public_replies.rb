# frozen_string_literal: true

# What the calls that publish a reply have in common, a person's own
# (capability meta-comment-actions) or one the AI has drafted (capability
# meta-comment-drafts), beside MetaThreadAnswers.
module Api::V1::Accounts::Inclamo::MetaPublicReplies
  extend ActiveSupport::Concern

  STATUSES = {
    not_found: :not_found, comment_deleted: :conflict, already_sending: :conflict, outcome_unknown: :conflict,
    under_hidden: :conflict, answered_meanwhile: :conflict, rate_limited: :bad_gateway, meta_unavailable: :bad_gateway,
    turn_not_open: :conflict, taken_over: :conflict, comment_hidden: :conflict, binding_changed: :conflict, ai_unavailable: :conflict
  }.freeze
  OPERATION_ID = /\A[\w-]{1,100}\z/

  private

  # The words of a reply stay out of the request log. `text` is too common a
  # name to be hidden in every request of the helpdesk.
  def process_action(*)
    hidden = request.get_header('action_dispatch.parameter_filter')
    request.set_header('action_dispatch.parameter_filter', [*hidden, /\Atext\z/])
    super
  end

  def answer_refused_actions
    yield
  rescue ::Inclamo::Meta::CommentActions::Refused => e
    refuse!(e.code, STATUSES.fetch(e.code, :unprocessable_entity))
  end

  # One press of the button.
  def operation_id
    params[:operation_id].to_s.match?(OPERATION_ID) ? params[:operation_id].to_s : refuse!(:invalid_operation)
  end

  def text
    params[:text] if params[:text].is_a?(String)
  end
end
