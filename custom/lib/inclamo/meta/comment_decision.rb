# frozen_string_literal: true

module Inclamo
  module Meta
    # What the AI service has decided about a turn (capability
    # meta-comment-agent; docs/ai-connector.md §5.6), and what the helpdesk
    # makes of it. What happens to each kind of comment was chosen when the
    # comments were set up; the AI service may be more careful than that, never
    # less. The thread is held from the look at the turn to the write, so an
    # answer that comes too late, twice, or after somebody took the thread over
    # changes nothing.
    class CommentDecision
      # `code` is what the API answers, `reason` what is wrong with the text.
      class Refused < StandardError
        attr_reader :code, :reason

        def initialize(code, reason = nil)
          super([code, reason].compact.join(' '))
          @code = code
          @reason = reason
        end
      end

      DISPOSITIONS = %w[reply skip handoff].freeze
      LANGUAGE = /\A[a-z]{2,3}(?:-[a-z0-9]{2,8})*\z/i

      # `decision`: the body of the request as it came.
      def initialize(turn, decision)
        @turn = turn
        @thread = turn.thread
        @category, @disposition, @urgent, @covers, @target, @text, @language =
          decision.values_at('category', 'disposition', 'urgent', 'covers', 'target', 'text', 'language')
      end

      # The state the turn is in then. Raises Refused.
      def call
        refuse!(:turn_not_open) unless @turn.state == 'asked'
        refuse!(:invalid_decision) unless named? && about_the_turn? && worded?

        # The store may take a moment to answer: nobody is held up meanwhile. A
        # person may ask for a draft in that moment, whatever the reply was for.
        @facts = PostFacts.of(@thread.post) if @disposition == 'reply'
        refusal = @thread.with_lock { settle }
        log(refusal || [@category, @turn.state])
        refuse!(*refusal) if refusal
        CommentDispatchJob.perform_later(@thread.account_id) if @turn.state == 'waiting'
        @turn.state
      end

      private

      def named?
        MetaCommentTurn::CATEGORIES.include?(@category) && DISPOSITIONS.include?(@disposition) && [true, false].include?(@urgent)
      end

      def about_the_turn?
        @covers.is_a?(Array) && (@covers - @turn.covers).empty? && @covers.include?(@target)
      end

      def worded?
        return false unless [@text, @language].all? { |one| one.nil? || (one.is_a?(String) && one.valid_encoding?) }
        return false if @disposition == 'reply' && @text.blank?

        @language.nil? || @language.match?(LANGUAGE)
      end

      # What becomes of the turn. Whoever asked for a draft gets one, whatever
      # the kind of comment.
      def fate
        return @disposition == 'reply' ? 'draft' : 'handed' if @turn.asked_by == 'person'
        return 'skipped' if left_unanswered?
        return 'handed' if @disposition == 'handoff' || @urgent || mode == 'staff'
        # Nobody has decided about the question that is left out.
        return about_all? ? 'skipped' : 'handed' if [@disposition, mode].include?('skip')

        by_itself? ? 'waiting' : 'draft'
      end

      # The AI has no answer to a question of one of the kinds that are chosen for,
      # and the administrator wants nobody called for that. The setting as it is
      # now, not when the AI was asked.
      def left_unanswered?
        @disposition == 'handoff' && !@urgent && Comments::CHOSEN.include?(@category) && about_all? && @thread.source.no_answer == 'skip'
      end

      # A reply that leaves one of the questions open would count as an answer to
      # all of them, so a person looks at it. So does one that is asked for only
      # because somebody has saved another product or link for the post: that is
      # never to publish anything.
      def by_itself?
        mode == 'automatic' && about_all? && !CommentTurns.rebound?(@turn)
      end

      def about_all?
        (@turn.covers - @covers).empty?
      end

      # As the administrator chose for this kind of comment.
      def mode
        @thread.source.every_mode.fetch(@category)
      end

      # Nil, or what the AI service is refused with.
      def settle
        return [:turn_not_open] unless still_asked?

        @turn.update!(category: @category)
        case fate
        when 'handed' then CommentTurns.give_up(@turn, handed_for, state: 'handed', urgent: @urgent || @category == 'complaint')
        when 'skipped' then @turn.finish('skipped', ('no_answer' if left_unanswered?))
        else return refused_text || keep
        end
        nil
      end

      def still_asked?
        ApplicationRecord.uncached { @turn.reload }
        @turn.state == 'asked' && @turn.created_at > CommentTurns::ANSWERED_WITHIN.ago && CommentTurns.current?(@turn)
      end

      def handed_for
        return @category if mode == 'staff'

        @disposition == 'skip' && about_all? ? 'no_reply' : 'ai_handoff'
      end

      # The AI may try once more with other words; then the team has it.
      def refused_text
        problem = AiText.problem(words, comment: target, facts: @facts)
        return unless problem

        code = problem == :no_product_facts ? problem : :unsafe_text
        @turn.problem ? CommentTurns.give_up(@turn, code.to_s) : @turn.update!(problem: code)
        [code, (problem if code == :unsafe_text)]
      end

      # What the store does not bear out word for word is a person's to look at.
      def keep
        language = @language || @thread.account.locale
        state = fate == 'waiting' && SureText.sure?(words, @facts, language) ? 'waiting' : 'draft'
        @turn.update!(state: state, comment: target, text: words, language: language, problem: nil, due_at: (Time.current if state == 'waiting'))
        nil
      end

      def target
        @thread.comments.find(@target)
      end

      # The AI may have marked its text by itself.
      def words
        AiMarker.strip(@text.delete("\u0000"))
      end

      def log(outcome)
        Rails.logger.info("[inclamo] comment turn #{@turn.uuid}: #{outcome.compact.join(' ')}")
      end

      def refuse!(...)
        raise Refused.new(...)
      end
    end
  end
end
