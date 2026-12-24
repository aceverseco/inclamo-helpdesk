# frozen_string_literal: true

module Inclamo
  module Meta
    # The AI's part in threads of comments as the workspace shows it
    # (capabilities meta-comment-handoff and meta-comment-drafts): who answers,
    # why the team has a thread, and the reply the AI has prepared. An account
    # without an AI service gets the same fields, with `available` false.
    class ThreadAi
      # The rows are those of CommentThreads.
      def initialize(account_id, rows)
        @account_id = account_id
        turns = MetaCommentTurn.where(thread_id: rows.map(&:id))
        @drafts = turns.where(state: %w[draft waiting]).index_by(&:thread_id)
        @last = turns.select('DISTINCT ON (thread_id) *').order(:thread_id, id: :desc).index_by(&:thread_id)
        @asked_at = MetaComment.waiting.where(thread_id: rows.map(&:id)).group(:thread_id).maximum(:created_at)
      end

      def of(row)
        {
          owner: owner(row), handoff_reason: row.handoff_reason,
          # Nothing is urgent any more once it is answered.
          urgent: row.urgent && row.needs_reply, ai: availability, ai_left: left(row), draft: draft(@drafts[row.id])
        }
      end

      private

      # A person whose user is deleted leaves the thread to the team.
      def owner(row)
        person = row.assignee
        { kind: row.owner == 'person' && person.nil? ? 'team' : row.owner, id: person&.id, name: person&.available_name }
      end

      def availability
        @availability ||= begin
          problem = CommentTurns.unavailable(@account_id)
          { available: problem.nil?, problem: problem }
        end
      end

      # Why a question that is the AI's gets no reply of it, or nil: it has left
      # the shopper's comments alone, or they were here before it and are not
      # asked about any more (UnaskedQuestions).
      def left(row)
        return unless row.owner == 'ai' && @asked_at[row.id] && connected_at

        turn = @last[row.id]
        if turn && turn.thread_revision == row.owner_revision && turn.created_at >= @asked_at[row.id]
          return ({ reason: 'skipped', category: turn.category } if turn.state == 'skipped')
        end

        came = [@asked_at[row.id], row.owned_since].compact.max
        { reason: 'not_asked', category: nil } if came < [connected_at, UnaskedQuestions::LOOKED_FOR.ago].min
      end

      def connected_at
        return @connected_at if defined?(@connected_at)

        connection = AiConnection.active_for(@account_id)
        @connected_at = connection && (connection.connected_at || connection.created_at)
      end

      def draft(turn)
        turn && {
          turn_id: turn.id, target_id: turn.comment_id, text: turn.text, marker: AiMarker.in(turn.language), category: turn.category,
          state: turn.state, due_at: turn.due_at&.utc&.iso8601, problem: turn.problem
        }
      end
    end
  end
end
