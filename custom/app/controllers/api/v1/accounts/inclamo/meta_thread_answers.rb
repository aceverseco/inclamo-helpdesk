# frozen_string_literal: true

# What the calls about the comments themselves (capabilities
# meta-comment-workspace and meta-comment-actions) have in common, beside
# MetaAnswers: they are for every member of the account it is offered to, and
# a thread, a comment or a source that is someone else's, lost or made up gets
# one and the same answer.
module Api::V1::Accounts::Inclamo::MetaThreadAnswers
  extend ActiveSupport::Concern
  include Api::V1::Accounts::Inclamo::MetaAnswers

  # Seconds for all the calls to Meta of one request: in production the web
  # server ends a request after 15.
  TIME_LIMIT = 12

  included do
    before_action :refuse_unless_offered
  end

  private

  def refuse_unless_offered
    refuse!(:not_offered, :not_found) unless ::Inclamo::Meta::Comments.offered_to?(Current.account.id)
  end

  def refusal_words(code)
    I18n.t("inclamo.meta_comment_threads.errors.#{code}", network: (@comment&.source&.network || 'meta').capitalize)
  end

  def chosen_source
    sources.find { |source| source.id == params[:source] } || refuse!(:not_found, :not_found)
  end

  def chosen_sources
    params[:source].present? ? [chosen_source] : sources
  end

  def detail(thread_id)
    row = ::Inclamo::Meta::CommentThreads.new(Current.account.id, sources).find(thread_id) || refuse!(:not_found, :not_found)
    presenter.detail(row)
  end

  def presenter
    @presenter ||= ::Inclamo::Meta::ThreadPresenter.new(Current.account.id, sources)
  end

  def deadline
    @deadline ||= ::Inclamo::Meta::Deadline.new(TIME_LIMIT)
  end
end
