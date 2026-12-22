# frozen_string_literal: true

module Inclamo
  module Comments
    # The commenters' conversations under one post, the one with the newest
    # comment first (capability social-comments): all of them, or those with a
    # comment that is hidden now. Under that filter the newest hidden comment is
    # the one shown, and it orders the list.
    class ConversationList
      PAGE = 25
      HIDDEN = 'hidden'

      COUNTERS = <<~SQL.squish.freeze
        thread_id, MAX(COALESCE(written_at, first_read_at)) AS commented_at, COUNT(*) AS comments_count,
        COUNT(*) FILTER (WHERE state = 'hidden') AS hidden_count,
        MAX(COALESCE(written_at, first_read_at)) FILTER (WHERE state = 'hidden') AS hidden_at
      SQL

      def initialize(post, filter: nil)
        @post = post
        @hidden = filter.to_s == HIDDEN
      end

      # { conversations: [...], page: {...} }
      def page(after: nil)
        time = "counted.#{@hidden ? 'hidden_at' : 'commented_at'}"
        threads, page = Keyset.page(scope, time: time, id: 'inclamo_comment_threads.id', after: after, size: PAGE)
        last = last_comments(threads)
        { conversations: threads.map { |thread| present(thread, last[thread.id]) }, page: page }
      end

      private

      def scope
        counted = Inclamo::Comment.received.where(post_id: @post.id).group(:thread_id).select(COUNTERS)
        threads = @post.threads.where.not(conversation_id: nil)
                       .joins("INNER JOIN (#{counted.to_sql}) counted ON counted.thread_id = inclamo_comment_threads.id")
                       .select('counted.comments_count', 'counted.hidden_count')
                       .preload(conversation: [:assignee, { contact: { avatar_attachment: :blob } }])
        @hidden ? threads.where('counted.hidden_count > 0') : threads
      end

      # Thread id => the comment the list shows, read in one query.
      def last_comments(threads)
        comments = Inclamo::Comment.received.where(thread_id: threads.map(&:id))
        comments = comments.hidden if @hidden
        newest = 'COALESCE(inclamo_comments.written_at, inclamo_comments.first_read_at) DESC, inclamo_comments.id DESC'
        comments.select('DISTINCT ON (inclamo_comments.thread_id) inclamo_comments.*')
                .order(Arel.sql("inclamo_comments.thread_id, #{newest}"))
                .preload(direct_message: :conversation).each { |comment| comment.association(:post).target = @post }.index_by(&:thread_id)
      end

      def present(thread, comment)
        conversation = thread.conversation
        contact = conversation.contact
        {
          id: conversation.display_id, status: conversation.status, assignee: conversation.assignee&.slice(:id, :name),
          commenter: { id: contact.id, name: contact.name, thumbnail: contact.avatar_url.presence },
          comments: thread.comments_count, hidden: thread.hidden_count, last_comment: comment && Presenter.comment(comment)
        }
      end
    end
  end
end
