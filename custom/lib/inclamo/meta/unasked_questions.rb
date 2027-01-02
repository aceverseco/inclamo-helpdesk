# frozen_string_literal: true

module Inclamo
  module Meta
    # Every minute, the AI's threads with a question that no turn has dealt with
    # (capability meta-comment-agent): its job was lost, no more could be asked,
    # or what the AI had made of it was overtaken. The AI is asked about them, the
    # oldest first and no more than the operator lets it. What it could not be
    # asked about for a day is too old for it: the team gets the thread, and
    # why. Nothing that was here before the AI was connected is touched.
    class UnaskedQuestions
      LOOKED_FOR = 1.day
      # A queue may be long: a thread that is in it is not put there again. Its
      # job says when it has come (`out_of_queue`); a job that was lost says
      # nothing, and the thread goes there again after this.
      QUEUED_FOR = 5.minutes

      # Of the turns that still stand, those on this question: none of before the
      # thread was returned to the AI.
      ON_THIS = <<~SQL.squish
        inclamo_meta_comment_turns.thread_id = inclamo_meta_comment_threads.id
        AND inclamo_meta_comment_turns.created_at >= inclamo_meta_comments.created_at
        AND inclamo_meta_comment_turns.thread_revision = inclamo_meta_comment_threads.owner_revision
      SQL
      OVERTAKEN = <<~SQL.squish
        INNER JOIN inclamo_ai_connections ON inclamo_ai_connections.account_id = inclamo_meta_comment_threads.account_id
        LEFT JOIN LATERAL (
          SELECT MAX(turns.updated_at) AS ended_at FROM inclamo_meta_comment_turns turns
          WHERE turns.thread_id = inclamo_meta_comment_threads.id AND turns.created_at >= inclamo_meta_comments.created_at AND turns.problem IN (:anew)
        ) overtaken ON TRUE
      SQL
      # Since when the AI could have been asked.
      CAME = 'GREATEST(inclamo_meta_comments.created_at, inclamo_meta_comment_threads.owned_since)'
      SINCE = "GREATEST(#{CAME}, overtaken.ended_at)".freeze
      ITS_OWN = 'overtaken.ended_at IS NOT NULL OR ' \
                "#{CAME} >= COALESCE(inclamo_ai_connections.connected_at, inclamo_ai_connections.created_at)".freeze

      def self.call
        new.call
      end

      def self.out_of_queue(thread_id)
        ::Redis::Alfred.delete(queued_key(thread_id))
      end

      def self.queued_key(thread_id)
        "inclamo:meta:comment-question:#{thread_id}"
      end

      def call
        found.group_by(&:account_id).each do |account_id, threads|
          next unless Comments.receiver_ready? && Comments.offered_to?(account_id)

          late, waiting = threads.partition { |thread| thread.asked_since < LOOKED_FOR.ago }
          late.each { |thread| give_up(thread) }
          ask(waiting, CommentLimits.current&.places_to_ask(account_id) || waiting.size)
        end
      end

      private

      def found
        overtaken = MetaCommentThread.sanitize_sql([OVERTAKEN, { anew: CommentTurns::ANEW }])
        questions = MetaComment.waiting.where(created_at: ..CommentTurns::GATHER.ago)
        MetaCommentThread.where(owner: 'ai').joins(:comments).merge(questions)
                         .joins(overtaken).merge(Comments.ai_connections)
                         .where.not(MetaCommentTurn.standing.where(ON_THIS).arel.exists).where("#{SINCE} >= ? OR #{ITS_OWN}", LOOKED_FOR.ago)
                         .group(:id).order(:last_comment_at)
                         .select('inclamo_meta_comment_threads.*', "MAX(#{SINCE}) AS asked_since")
      end

      def ask(threads, places)
        threads.lazy.select { |thread| first?(thread) }.first(places).each { |thread| CommentQuestionJob.perform_later(thread.id) }
      end

      def first?(thread)
        ::Redis::Alfred.set(self.class.queued_key(thread.id), '1', nx: true, ex: QUEUED_FOR.to_i)
      end

      def give_up(thread)
        thread.with_lock do
          next if thread.open_turn

          last = thread.turns.order(:id).last&.problem
          ThreadOwnership.hand_over(thread, reason: CommentTurns::ANEW.include?(last) ? last : 'not_asked')
        end
      end
    end
  end
end
