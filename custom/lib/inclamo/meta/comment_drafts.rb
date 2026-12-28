# frozen_string_literal: true

module Inclamo
  module Meta
    # What a person does with a reply the AI has drafted (capability
    # meta-comment-drafts): publishes it, in other words if they like, or
    # rejects it. A draft is published once, by whoever is first; a colleague
    # who approves it at the same moment gets what became of it. The thread
    # stays with its owner either way.
    class CommentDrafts
      # Why a turn ended, as a refusal says it. Any other end: :turn_not_open.
      ENDED = {
        'taken_over' => :taken_over, 'comment_deleted' => :comment_deleted, 'comment_hidden' => :comment_hidden, 'answered' => :answered_meanwhile,
        'binding_changed' => :binding_changed, 'ai_disconnected' => :ai_unavailable
      }.freeze
      # What is wrong with the person, or passes by itself, is not kept with the draft.
      NOT_KEPT = %i[not_found already_sending].freeze
      # Seconds between two looks at what the first approval comes to.
      LOOK_EVERY = 0.25

      def initialize(turn, user:, deadline:)
        @turn = turn
        @user = user
        @deadline = deadline
      end

      # `text` comes without the marker, which is put at its end here whatever
      # the person has made of it. What the store has written by now is
      # taken as seen; whatever comes later holds the reply back.
      def approve(text, operation_id)
        words = AiMarker.strip(text.to_s.delete("\u0000"))
        refuse!(:text_empty) if words.empty?
        reply = AiMarker.add(words, @turn.language)
        actions = CommentActions.new(@turn.comment, user: @user, deadline: @deadline)
        actions.publishable(reply) # A text that has to be changed does not touch the draft.
        return answer_as_the_first unless claim(words)

        publish(actions, reply, operation_id)
      end

      # Also a reply that waits for its place. One that is rejected already stays so.
      def reject
        @turn.thread.with_lock do
          fresh
          @turn.finish('rejected') if @turn.unsent?
        end
        refuse_ended unless @turn.state == 'rejected'
      end

      private

      # Takes the draft for this approval, unless somebody was first or
      # something has overtaken it since it was shown.
      def claim(words)
        thread = @turn.thread
        thread.with_lock do
          next false if fresh.state != 'draft' || @turn.end_if_overtaken

          @seen = ApplicationRecord.uncached { thread.comments.where(kind: 'store').maximum(:id).to_i }
          @turn.update!(state: 'sending', text: words, edited: @turn.edited || words != @turn.text, problem: nil)
        end
      end

      def publish(actions, reply, operation_id)
        actions.reply(reply, operation_id, seen: @seen, turn: @turn)
        @turn.settle
      rescue StandardError => e
        code = e.code if e.is_a?(CommentActions::Refused) && NOT_KEPT.exclude?(e.code)
        @turn.settle(code)
        raise
      end

      def answer_as_the_first
        while @turn.state == 'sending'
          sleep [LOOK_EVERY, @deadline.left].min
          fresh
        end
        # Handed back: what stood in the way of the first stands in the way of this one.
        refuse!(@turn.problem&.to_sym || :already_sending) if @turn.state == 'draft'
        refuse_ended unless @turn.state == 'sent'
      rescue Error
        refuse!(:already_sending)
      end

      def refuse_ended
        refuse!(@turn.state == 'unknown' ? :outcome_unknown : ENDED.fetch(@turn.problem, :turn_not_open))
      end

      # A request remembers what it has read, and others were at work since.
      def fresh
        ApplicationRecord.uncached { @turn.reload }
      end

      def refuse!(code)
        raise CommentActions::Refused, code
      end
    end
  end
end
