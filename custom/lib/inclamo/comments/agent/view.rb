# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # What a turn reads of its comment (GET …/comment, docs/ai-connector.md
      # §5.6): the post with its product as the store has it now, the comment, what
      # was said around it, and what the platform and the time still permit.
      class View
        THREAD = 30
        VIDEO = /video|reel/i
        STATES = { Inclamo::Comment::DELETED_BY_AUTHOR => 'deleted', Inclamo::Comment::DELETED_BY_STORE => 'deleted' }.freeze
        # The contract's word for each action of the platform.
        ALLOWED = { reply: :public_reply, send_product: :private_message, private_message: :private_message, hide: :hide, like: :like }.freeze

        def initialize(comment)
          @comment = comment
          @post = comment.post
        end

        def as_json(*)
          {
            platform: @comment.platform, post: post, comment: entry(@comment).slice(:id, :text, :created_at, :attachment).merge(author: @comment.author_name),
            thread: around.map { |one| entry(one).merge(author: author(one), waiting: waiting.include?(one.id)) }, allowed: allowed, where_to_buy: where_to_buy
          }
        end

        private

        def post
          confirmed = @post.product_confirmed?
          {
            id: @post.id.to_s, kind: kind, caption: @post.caption.to_s, url: @post.permalink,
            product: (Product.shown(@post.account, @post.product_id) if confirmed),
            suggested_product: (Product.shown(@post.account, @post.suggested_product_id, @post.suggested_variant_id) unless confirmed)
          }
        end

        def kind
          return 'ad' if @post.ad

          @post.media_type.to_s.match?(VIDEO) ? 'video' : 'post'
        end

        def around
          @around ||= @comment.thread.comments.order(written_at: :desc, id: :desc).limit(THREAD).to_a.reverse
        end

        def entry(one)
          deleted = one.deleted_on_platform?
          { id: one.id.to_s, text: deleted ? '' : one.text.to_s, created_at: one.written_at&.utc&.iso8601, state: STATES.fetch(one.state, one.state),
            attachment: (one.attachment_type unless deleted) }
        end

        def author(one)
          return 'person' unless one.own?

          by_agent.include?(one.message_id) ? 'agent' : 'store'
        end

        def by_agent
          @by_agent ||= Inclamo::CommentProposal.where(message_id: around.filter_map(&:message_id)).pluck(:message_id)
        end

        # The comments nobody has finished a turn at: the agent's next finish ends
        # those written before its comment too.
        def waiting
          @waiting ||= Inclamo::CommentTurn.waiting.where(comment_id: around.map(&:id)).pluck(:comment_id)
        end

        def allowed
          rules = @comment.platform_rules
          allowed = ALLOWED.transform_values { |action| rules.refusal(action, @comment).nil? }
          allowed.merge(reply: allowed[:reply] && !@comment.hidden?)
        end

        # Where a platform without private messages sends a buyer to.
        def where_to_buy
          @comment.comment_account.where_to_buy
        end
      end
    end
  end
end
