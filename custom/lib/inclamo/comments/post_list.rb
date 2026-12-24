# frozen_string_literal: true

module Inclamo
  module Comments
    # The posts with comments, the most recently active first, and their counters
    # (capability social-comments). The counters of a page are one query.
    module PostList
      PAGE = 20

      # What the counters count, of the comments other people wrote: the
      # conversations that wait for a person, and the comments still on the
      # platform that opened a conversation, those of them that are hidden, and
      # the older ones that opened none.
      COUNTERS = {
        waiting: 'COUNT(DISTINCT inclamo_comments.thread_id) FILTER (WHERE conversations.status = :open)',
        received: 'COUNT(*) FILTER (WHERE inclamo_comments.thread_id IS NOT NULL AND inclamo_comments.state NOT IN (:deleted))',
        hidden: 'COUNT(*) FILTER (WHERE inclamo_comments.thread_id IS NOT NULL AND inclamo_comments.state = :hidden)',
        older: 'COUNT(*) FILTER (WHERE inclamo_comments.thread_id IS NULL AND inclamo_comments.state NOT IN (:deleted))'
      }.freeze

      module_function

      # { posts: [...], page: {...} } of the posts in `scope`.
      def page(scope, after: nil)
        commented = scope.where(id: Inclamo::Comment.where(own: false).select(:post_id))
        posts, page = Keyset.page(commented.includes(:comment_account),
                                  time: 'inclamo_comment_posts.active_at', id: 'inclamo_comment_posts.id', after: after, size: PAGE)
        counts = counts(posts.map(&:id))
        Inclamo::CommentPost.read_bound(posts)
        bindings = bindings_of(posts)
        { posts: posts.map { |post| Presenter.post(post, bindings: bindings, counts: counts.fetch(post.id)) }, page: page }
      end

      def one(post)
        Presenter.post(post, bindings: bindings_of([post]), counts: counts([post.id]).fetch(post.id))
      end

      def bindings_of(posts)
        products = Shopify::ProductFacts.new(Shopify::Catalogue.new(posts.first&.account_id))
        Meta::BindingPresenter.new(products, posts.filter_map(&:bound))
      end

      # Post id => { waiting:, received:, hidden:, older: }.
      def counts(post_ids)
        values = { open: Conversation.statuses[:open], hidden: Inclamo::Comment::HIDDEN, deleted: Inclamo::Comment::DELETED_STATES }
        columns = COUNTERS.values.map { |sql| Arel.sql(Inclamo::Comment.sanitize_sql([sql, values])) }
        rows = Inclamo::Comment.where(post_id: post_ids, own: false).left_joins(thread: :conversation).group(:post_id).pluck(:post_id, *columns)
        found = rows.to_h { |id, *counted| [id, COUNTERS.keys.zip(counted).to_h] }
        post_ids.index_with { |id| found[id] || COUNTERS.transform_values { 0 } }
      end
    end
  end
end
