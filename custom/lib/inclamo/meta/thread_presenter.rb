# frozen_string_literal: true

module Inclamo
  module Meta
    # Threads of comments as the workspace shows them (capability
    # meta-comment-workspace): the post on the gallery's card with what is
    # bound to it, and each comment with what became of it. The rows are those
    # of CommentThreads.
    class ThreadPresenter
      # Seconds: a thread is shown without knowing whether it can be answered
      # rather than late.
      ACCESS_LIMIT = 3

      # `sources`: the Inclamo::Meta::Source the member sees now.
      def initialize(account_id, sources)
        @account_id = account_id
        @sources = sources.index_by(&:id)
      end

      def list(rows)
        bindings = MetaPostBinding.of_sources(@account_id, @sources.values).where(publication_id: rows.map { |row| row.post.publication_id })
                                  .includes(:updated_by).index_by(&:key)
        presenter = BindingPresenter.new(Shopify::ProductFacts.new(Shopify::Catalogue.new(@account_id)), bindings.values)
        latest = latest_comments(rows)
        ai = ThreadAi.new(@account_id, rows)
        rows.map { |row| summary(row, latest[row.id], bindings, presenter).merge(ai.of(row)) }
      end

      # One thread with its comments, the oldest first, and whether Meta takes
      # an answer to them now.
      def detail(row)
        list([row]).first.merge(comments: ThreadComments.new(row, source_of(row)).call, answer: answer(source_of(row)))
      end

      # Those of the sources that are set up, and how asking Meta for them went.
      def set_up_sources
        setups = MetaCommentSource.where(account_id: @account_id, inbox_id: @sources.values.map { |source| source.inbox.id }).index_by(&:source)
        @sources.values.filter_map do |source|
          setup = setups[source.id]
          next unless setup

          { id: source.id, network: source.network, name: source.name, inbox_id: source.inbox.id,
            refreshed_at: setup.refreshed_at&.utc&.iso8601, problem: setup.refresh_problem }
        end
      end

      private

      def source_of(row)
        @sources.fetch(row.source.source)
      end

      def summary(row, last, bindings, presenter)
        source = source_of(row)
        {
          id: row.id, source: source.id, network: source.network, account_name: source.name, author: { name: row.author_name },
          status: status(row), last_comment: last && last_comment(last),
          # Of the comment the card shows: a later one may be deleted.
          last_comment_at: (last&.written_at || row.last_comment_at).utc.iso8601,
          post: post(row.post, source, bindings, presenter)
        }
      end

      def status(row)
        return 'needs_reply' if row.needs_reply
        return 'answered' if row.answered

        row.hidden ? 'hidden' : 'none'
      end

      # The last comment of each that is still there; a deleted one only where
      # nothing else is left.
      def latest_comments(rows)
        MetaComment.where(thread_id: rows.map(&:id)).select('DISTINCT ON (thread_id) *')
                   .order(Arel.sql("thread_id, state = 'deleted', written_at DESC, id DESC")).index_by(&:thread_id)
      end

      def last_comment(comment)
        { text: (comment.text unless comment.deleted?), attachment_type: (comment.attachment_type unless comment.deleted?),
          own: comment.store?, state: comment.state }
      end

      # As a card of the gallery (Gallery#present).
      def post(post, source, bindings, presenter)
        ref = PublicationRef.issue(@account_id, Publication.new(source: source, id: post.publication_id))
        {
          ref: ref,
          publication: {
            ref: ref, id: post.publication_id, source: source.id, network: source.network, type: post.kind, caption: post.caption,
            account_name: source.name, permalink: post.permalink, preview_url: post.preview_url,
            published_at: post.published_at&.utc&.iso8601, bindable: true, binding: presenter.call(bindings[post.key])
          }
        }
      end

      def answer(source)
        channel = source.inbox.channel
        access = CommentAccess.of(source, GrantsReader.read([channel], deadline: Deadline.new(ACCESS_LIMIT)).fetch(channel.id))
        { allowed: access.answer, problem: (access.status unless access.answer) }
      end
    end
  end
end
