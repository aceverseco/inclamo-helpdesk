# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # How often the agent may speak for an account (capability
      # social-comments). Asked and taken in one step: Decision holds the lock of
      # the comment account from here to the proposal's row, so of two turns at
      # once only one gets the last place.
      #
      # A reply counts from the moment it is taken, not from its publication, and
      # one a person sent from a draft counts too. No limit holds a person back.
      class Pace
        PER_THREAD = 2
        PER_POST = 20
        PER_ACCOUNT = 60
        PER_TIKTOK_ACCOUNT = 30
        WINDOW = 1.hour
        # The second of two replies waits: it is late, never refused.
        APART = 20.seconds
        PRIVATE_EVERY = 1.day
        SAME_TEXT_EVERY = 7.days
        # What a proposal of these states says, or may still say, in public.
        SAID = %w[draft taken done failed unknown].freeze

        def self.digest(text)
          Digest::SHA256.hexdigest(text.to_s.unicode_normalize(:nfkc).downcase.gsub(/[^[:alnum:]]+/, ' ').strip)
        end

        # When the account's last reply left, or nil: its message was written then.
        def self.left_at(store)
          Inclamo::CommentProposal.replies.where(comment_account_id: store.id).where.not(message_id: nil).maximum(:publish_at)
        end

        def initialize(comment, now: Time.current)
          @comment = comment
          @store = comment.comment_account
          @now = now
        end

        # Raises Refused when a public reply has no place. `by_itself` is false for
        # a draft, which takes no place until a person sends it.
        def reply!(text, by_itself:)
          raise Refused, :already_sent if answered?
          raise Refused, :repeated_text if said_lately?(text)
          raise Refused, :limit if of_store.of_thread(@comment.thread).count >= PER_THREAD
          return unless by_itself

          hold!(lately.where(inclamo_comments: { post_id: @comment.post_id }), PER_POST, kind: 'replies_post', post: @comment.post)
          hold!(lately, per_account, kind: 'replies_account')
        end

        def private_message!
          raise Refused, :limit if written_lately?
        end

        # When a reply taken now leaves.
        def next_moment
          last = of_store.maximum(:publish_at)
          [@now, (last + APART if last)].compact.max
        end

        private

        # By the agent, by a person here, or in the platform's own app.
        def answered?
          @comment.reply_external_id.present? || @comment.actions.public_replies.where.not(outcome: 'refused').exists?
        end

        def said_lately?(text)
          Inclamo::CommentProposal.where(comment_account_id: @store.id, text_digest: self.class.digest(text), state: SAID, created_at: SAME_TEXT_EVERY.ago..)
                                  .where.not(comment_id: @comment.id).exists?
        end

        def of_store
          Inclamo::CommentProposal.replies.out.where(comment_account_id: @store.id)
        end

        def lately
          of_store.joins(:comment).where('inclamo_comment_proposals.publish_at > ?', @now - WINDOW)
        end

        def per_account
          @store.platform == 'tiktok' ? PER_TIKTOK_ACCOUNT : PER_ACCOUNT
        end

        def hold!(replies, most, kind:, post: nil)
          return if replies.count < most

          raise Refused.new(:limit, limit: { kind: kind, post: post, ends_at: replies.minimum(:publish_at) + WINDOW })
        end

        # To this person, by the agent or by anybody.
        def written_lately?
          since = @now - PRIVATE_EVERY
          of_person = Inclamo::Comment.joins(:post).where(author_id: @comment.author_id, inclamo_comment_posts: { comment_account_id: @store.id })
          of_person.where(private_message_at: since..).where.not(private_message_state: 'refused').exists? ||
            Inclamo::CommentProposal.private_ones.taken.where(comment_id: of_person.select(:id), created_at: since..).exists?
        end
      end
    end
  end
end
