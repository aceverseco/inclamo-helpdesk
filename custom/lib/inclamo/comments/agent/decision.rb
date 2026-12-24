# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # What becomes of an action the agent proposes for a comment (capability
      # social-comments, docs/ai-connector.md §5.6): done, kept as a draft, or
      # refused with a reason. The only way out for the agent, so the mode, the
      # marker, the limits and the private message's rules stand in one place.
      #
      # The store and the AI service are asked before any lock. Then, under the
      # lock of the comment account and the conversation, the conversation must
      # still be the agent's, and the proposal takes its place in the limits. The
      # platform is called after that, without a lock.
      class Decision
        # The platform's rules and answers (Platform#refusal, NotAllowed) in the
        # contract's words. Any other code says that nothing is known to have
        # happened, or that the store or the platform cannot be reached.
        REASONS = {
          'unsupported' => 'not_offered', 'own_comment' => 'not_offered', 'platform_refused' => 'not_offered', 'permission_missing' => 'not_offered',
          'private_message_sent' => 'already_sent', 'private_message_too_late' => 'too_late', 'comment_hidden' => 'comment_hidden',
          'tiktok_comment_hidden' => 'comment_hidden', 'first_comment_hidden' => 'comment_hidden', 'tiktok_permission_missing' => 'not_offered',
          'text_too_long' => 'text_too_long', 'product_not_found' => 'product_not_available'
        }.freeze

        # What the agent is told.
        Answer = Data.define(:outcome, :id, :reason) do
          def as_json(*)
            outcome == 'refused' ? { outcome: outcome, reason: reason } : { outcome: outcome, id: id }
          end
        end

        def initialize(conversation:, request:)
          @conversation = conversation
          @request = request
        end

        # Raises NotTaken when the call is not answered with an outcome.
        def call
          @turn = Turns.of_comment!(@conversation, @request.comment_id)
          @comment = @turn.comment
          answer_to(earlier || decide)
        rescue Refused => e
          refused(e)
        rescue NotAllowed => e
          raise NotTaken.comment_deleted if e.code == 'comment_deleted'
          raise NotTaken.platform_unavailable unless REASONS.key?(e.code)

          refused(Refused.new(REASONS.fetch(e.code)))
        ensure
          # The turn's time counts from its last action.
          @turn&.heard! if @turn&.reload&.open?
        end

        private

        # The same action for the same comment, unless it was refused.
        def earlier
          @comment.proposals.where(action: @request.action).where.not(state: 'refused').first
        end

        def answer_to(proposal)
          raise NotTaken.platform_unavailable if proposal.unknown?

          # The first answer is given again, whatever a person made of the draft since.
          draft = proposal.draft? || proposal.decided_at || (proposal.withdrawn? && proposal.publish_at.nil?)
          Answer.new(outcome: draft ? 'draft' : 'done', id: proposal.id.to_s, reason: nil)
        end

        def decide
          check!
          reserve!.tap { carry_out(@taken) if @taken }
        end

        # --- what is asked before anything is taken ------------------------------

        def check!
          check_mode!
          refuse('topic_off') if @modes.any? { |mode| Topics.off?(@comment.account_id, mode.category) }
          check_platform!
          refuse(Guard.refusal(@request.text)) if @request.text && (@request.reply? || @request.private?)
          refuse('text_too_long') if @request.reply? && Publication.too_long?(@comment, @request.text, @request.language)
          check_product! if @request.product?
          check_private_text! if @request.private?
        end

        # Asked again once the comment's place is locked: another call may have
        # named it something else, or an administrator changed the mode.
        def check_mode!
          @modes = Policy.modes(@comment, @request.category)
          refuse(Policy.refusal(@modes, @request.category, @request.action))
        end

        def refuse(reason)
          raise Refused, reason if reason
        end

        def check_platform!
          reason = @comment.platform_rules.refusal(kind, @comment)&.to_s
          raise NotAllowed, reason if reason && Carrier::DONE_BEFORE.exclude?(reason)

          refuse('comment_hidden') if @request.reply? && @comment.hidden?
          refuse_paused! if @request.reply?
        end

        # Each comment left to the team by the pause is counted once.
        def refuse_paused!
          pause = Stops.pause_of(@comment.comment_account)
          return unless pause

          Stops.passed_by_pause!(pause) unless @comment.proposals.refused.exists?(reason: 'paused')
          refuse('paused')
        end

        # The product a person confirmed for the post, or one the comment itself
        # names; never one the agent only suggested.
        def check_product!
          id = Product.gid('Product', @request.product_id)
          confirmed = @comment.post.product_id == id
          refuse('no_product') unless confirmed || @comment.text.present?
          @product = Product.find(@comment.account, id, @request.variant_id)
          refuse('no_product') unless confirmed || @product.named_in?(@comment.text)
          refuse('product_not_available') unless @product.available?
        end

        def check_private_text!
          text = Carrier.private_text(proposed, @product)
          rules = @comment.platform_rules
          reason = @product ? @product.offer.text_refusal(text, rules) : rules.private_text_refusal(text)
          raise NotAllowed, reason if reason

          @checked = true
        end

        # --- the place it takes --------------------------------------------------

        def reserve!
          store = @comment.comment_account
          store.with_lock do
            conversation = Conversation.lock.find(@conversation.id)
            raise NotTaken.not_pending(conversation.status) unless conversation.pending?
            raise NotTaken.comment_deleted if @comment.reload.deleted_on_platform?

            found = earlier
            next found if found

            check_mode!
            take!(Pace.new(@comment))
          end
        rescue Refused => e
          # Written after the lock, which the refusal rolled back.
          Stops.limited!(e.limit[:kind], store: store, post: e.limit[:post], ends_at: e.limit[:ends_at]) if e.limit
          raise
        end

        def take!(pace)
          by_itself = Policy.by_itself?(@modes, @request.action)
          pace.reply!(@request.text, by_itself: by_itself) if @request.reply?
          pace.private_message! if @request.private? && by_itself
          proposal = proposed
          proposal.update!(state: by_itself ? 'taken' : 'draft', publish_at: (pace.next_moment if @request.reply? && by_itself))
          @taken = proposal if by_itself
          proposal
        end

        def proposed
          Inclamo::CommentProposal.new(
            account_id: @comment.account_id, comment_account: @comment.comment_account, comment: @comment, action: @request.action,
            category: @request.category, language: @request.language, introduction: (@request.introduction if @request.private?),
            proposed_text: (@request.text if @request.reply? || @request.private?), text_digest: (Pace.digest(@request.text) if @request.reply?),
            product_id: @product&.product_id, variant_id: @product&.variant_id, product_title: @product&.title&.first(255)
          ).tap { |one| one.added_length = Room.added(one, @product, @comment.platform_rules) if @request.private? && @checked }
        end

        def carry_out(proposal)
          return PublishReplyJob.set(wait_until: proposal.publish_at).perform_later(proposal.id) if proposal.reply?

          Carrier.new(proposal).carry_out!
        end

        # --- a refusal -----------------------------------------------------------

        # Kept for the team, and for how the turn ends.
        def refused(error)
          return refuse_taken(error) if @taken

          proposed.update!(state: 'refused', reason: error.reason, proposed_text: nil, text_digest: nil, introduction: nil)
          Answer.new(outcome: 'refused', id: nil, reason: error.reason)
        end

        # Carrier has settled it with the platform's word.
        def refuse_taken(error)
          @taken.update!(reason: error.reason)
          Answer.new(outcome: 'refused', id: nil, reason: error.reason)
        end

        def kind
          Inclamo::CommentProposal::KINDS.fetch(@request.action)
        end
      end
    end
  end
end
