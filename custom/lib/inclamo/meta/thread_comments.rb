# frozen_string_literal: true

module Inclamo
  module Meta
    # The comments of one thread as the workspace shows them (capability
    # meta-comment-workspace), the oldest first, each with what the helpdesk
    # did about it.
    class ThreadComments
      def initialize(thread, source)
        @thread = thread
        @comments = thread.comments.order(:written_at, :id).to_a
        @source = source
        @setup = thread.source
      end

      def call
        @comments.map do |comment|
          {
            id: comment.id, kind: comment.kind, own: comment.store?, author_name: comment.store? ? @source.name : @thread.author_name,
            **words(comment), written_at: time(comment.written_at), state: comment.state, answered_at: time(comment.answered_at),
            parent_id: ids[comment.parent_external_id], reply_place: reply_place(comment), sent_by: sent_by(comment), by_ai: by_ai?(comment),
            pending: pending(comment)
          }
        end
      end

      private

      def words(comment)
        return { text: nil, attachment_type: nil, permalink: nil } if comment.deleted?

        { text: comment.text, attachment_type: comment.attachment_type, permalink: comment.permalink }
      end

      def time(value)
        value&.utc&.iso8601
      end

      def reply_place(comment)
        place = CommentActions.place(comment)
        { under_id: ids[place.external_id], prefix: place.prefix, hidden: around[place.external_id]&.state == 'hidden' }
      end

      # { Meta's id => ours }
      def ids
        @ids ||= around.transform_values(&:id)
      end

      # These comments and those they stand under, which may be in the thread of
      # another shopper, by Meta's id.
      def around
        @around ||= @setup.comments.where(external_id: @comments.flat_map { |one| [one.external_id, one.parent_external_id] }.compact.uniq)
                          .where.not(thread_id: nil).select(:id, :external_id, :state).index_by(&:external_id)
      end

      # Who sent a reply of the store from here; nil when the AI did by itself, and
      # when it came from Meta's own apps.
      def sent_by(comment)
        user = sent[comment.external_id]&.user if comment.store?
        user && { id: user.id, name: user.available_name }
      end

      # Whether it began as the AI's, whoever approved or changed it. Where the
      # operator has the AI off for comments nothing is said of it.
      def by_ai?(comment)
        return false unless Comments.ai_offered_to?(@setup.account_id)

        @by_ai ||= MetaCommentTurn.where(action_id: sent.values.map(&:id)).pluck(:action_id).to_set
        comment.store? && @by_ai.include?(sent[comment.external_id]&.id)
      end

      # The replies sent from here, by Meta's id.
      def sent
        @sent ||= MetaCommentAction.where(kind: 'reply', state: 'done', external_id: @comments.select(&:store?).map(&:external_id),
                                          comment_id: @setup.comments.select(:id)).includes(:user).index_by(&:external_id)
      end

      def pending(comment)
        action = unanswered(comment).first unless comment.deleted?
        action && { action_id: action.id, kind: action.kind, state: CommentActions.unknown?(action) ? 'unknown' : 'sending', text: action.text }
      end

      # What was asked of Meta last and has no answer yet. A reply that may be out
      # comes first: it holds the next one back (CommentActions#reply_open?),
      # whatever was refused or moderated after it.
      def unanswered(comment)
        @asked ||= MetaCommentAction.where(comment_id: @comments.map(&:id)).where.not(state: 'refused').order(:updated_at, :id).group_by(&:comment_id)
        replies, others = @asked.fetch(comment.id, []).partition { |one| one.kind == 'reply' }
        [replies.last, others.last].compact.reject { |one| settled?(one) }
      end

      # Whether a comment was hidden is seen by the next refresh; a reply may
      # stay unknown.
      def settled?(action)
        return true if action.state == 'done'

        seen_since = @setup.refresh_problem.nil? && @setup.refreshed_at.to_i > action.updated_at.to_i
        action.kind != 'reply' && CommentActions.unknown?(action) && seen_since
      end
    end
  end
end
