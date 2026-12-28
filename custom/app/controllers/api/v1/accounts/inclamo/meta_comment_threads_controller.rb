# frozen_string_literal: true

# Comments under published posts and Reels, a thread for each shopper under
# each post (capability meta-comment-workspace), for the members of the
# sources' inboxes. Only `refresh` asks Meta for comments. `take` and
# `give_back` say who answers in a thread (capability meta-comment-handoff),
# `prepare` asks the AI for a draft; neither sends anything.
class Api::V1::Accounts::Inclamo::MetaCommentThreadsController < Api::V1::Accounts::BaseController
  include Api::V1::Accounts::Inclamo::MetaThreadAnswers

  # Sources refreshed at a time: each holds a database connection of its own.
  AT_ONCE = 4
  # Seconds to wait for somebody else's look at a source, and between the tries.
  WAIT_FOR = 6
  TRY_EVERY = 0.5

  # GET .../meta/comment-threads?filter=&source=&query=&cursor=
  def index
    page = ::Inclamo::Meta::CommentThreads.new(Current.account.id, chosen_sources)
                                          .page(filter: filter, query: params[:query], cursor: params[:cursor])
    render json: { threads: presenter.list(page.rows), counts: page.counts, next: page.next, sources: presenter.set_up_sources }
  rescue ::Inclamo::Meta::CommentThreads::InvalidCursor
    refuse!(:invalid_cursor)
  end

  # GET .../meta/comment-threads/:id
  def show
    render json: detail(params[:id])
  end

  # POST .../meta/comment-threads/refresh { source }
  def refresh
    unread = ask_for(chosen_setups, deadline)
    # The threads wrote it with connections of their own.
    given = ApplicationRecord.uncached { presenter.set_up_sources }
    # An earlier look is not passed off as this one.
    given.each { |source| source[:problem] ||= ::Inclamo::Meta::Error::UNAVAILABLE if unread.include?(source[:id]) }
    render json: { sources: given }
  end

  # POST .../meta/comment-threads/:id/take
  def take
    ::Inclamo::Meta::ThreadOwnership.take(thread, Current.user)
    render json: { thread: detail(thread.id) }
  end

  # POST .../meta/comment-threads/:id/return
  # What the shopper still waits for is the AI's to answer from here on.
  def give_back
    ::Inclamo::Meta::CommentTurns.later(thread) if ::Inclamo::Meta::ThreadOwnership.return_to_ai(thread)
    render json: { thread: detail(thread.id) }
  end

  # POST .../meta/comment-threads/:id/draft
  def prepare
    asked = ::Inclamo::Meta::CommentTurns.ask(thread, asked_by: 'person', user: Current.user)
    refuse!(asked, :conflict) if asked.is_a?(Symbol)
    render json: { thread: detail(thread.id) }, status: :accepted
  end

  private

  def thread
    @thread ||= ::Inclamo::MetaCommentThread.of_sources(Current.account.id, sources).find_by(id: params[:id]) || refuse!(:not_found, :not_found)
  end

  def filter
    asked = params[:filter].presence || 'all'
    ::Inclamo::Meta::CommentThreads::FILTERS.include?(asked) ? asked : refuse!(:invalid_filter)
  end

  def chosen_setups
    setups = ::Inclamo::MetaCommentSource.where(account_id: Current.account.id, inbox_id: sources.map { |source| source.inbox.id }).index_by(&:source)
    chosen_sources.filter_map { |source| setups[source.id] }
  end

  # The sources that Meta was not asked about.
  def ask_for(setups, limit)
    setups.each_slice(AT_ONCE).flat_map do |some|
      some.map { |setup| [setup.source, Thread.new { ask_meta(setup, limit) }] }.filter_map { |source, asking| source unless asking.value }
    end
  end

  # Whether Meta was asked now. What it refuses is written down with the source.
  # The helpdesk may be asking by itself, since before what the person wants to
  # see: that is waited for. Whatever else goes wrong with one source must not
  # take the others with it, and one that no time is left for stays as it was:
  # the helpdesk asks again by itself in a few minutes.
  def ask_meta(setup, limit)
    patience = ::Inclamo::Meta::Deadline.new(WAIT_FOR)
    until read_now(setup, limit)
      patience.left
      sleep TRY_EVERY
    end
    true
  rescue StandardError => e
    Rails.logger.error("Inclamo: the comments of #{setup.source} were not refreshed. #{e.class}")
    false
  end

  # Nil while somebody else is at it.
  def read_now(setup, limit)
    limit.left
    ActiveRecord::Base.connection_pool.with_connection { ::Inclamo::Meta::CommentRefresh.call(setup, deadline: limit, force: true) }
  end
end
