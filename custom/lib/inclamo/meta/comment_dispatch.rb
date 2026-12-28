# frozen_string_literal: true

module Inclamo
  module Meta
    # Sends the replies the AI may send by itself (capability
    # meta-comment-dispatch), one at a time and in the order they were asked
    # for, as far as the operator's limits and Meta's let it. A reply that has to
    # wait keeps its place and goes by itself later. Everything is looked at
    # again at the moment of sending; whatever no longer goes ends with a reason
    # or is a draft for a person, and one that Meta did not answer about is never
    # sent again by itself.
    class CommentDispatch
      TIME_LIMIT = 20 # seconds for all the calls to Meta of one reply
      # What passes without anybody doing something.
      PASSING = %i[rate_limited meta_unavailable already_sending].freeze
      # Meta counts by the hour and does not say here when it takes the next
      # one: it is asked again after as long as it has been refusing, within
      # these.
      AGAIN_AFTER = ((5.minutes)..(1.hour))

      # Sends the next reply of the account, if one may go. Whether one was sent
      # or tried: then the next may be due.
      def self.call(account_id)
        new(account_id).call
      end

      # The accounts with a reply to look at now. Those kept back for want of
      # limits have their turn as soon as there are any.
      def self.due_accounts
        due = MetaCommentTurn.where(state: 'waiting', due_at: ..Time.current)
        due = due.or(MetaCommentTurn.where(state: 'waiting', due_at: nil)) if CommentLimits.current
        MetaCommentThread.where(id: due.select(:thread_id)).distinct.pluck(:account_id)
      end

      # Turns whose sender was cut off. One that has not reached Meta goes back
      # to its place; of the others Meta's comments tell (MetaCommentTurn#settle).
      def self.pick_up_cut_off
        cut_off = MetaCommentTurn.where(state: 'sending', updated_at: ...CommentActions::AT_WORK_FOR.ago).where.not(due_at: nil)
        cut_off.includes(:action, :thread).select { |turn| turn.action.nil? || turn.action.state == 'refused' }.each do |turn|
          turn.thread.with_lock { turn.update!(state: 'waiting') if turn.reload.state == 'sending' }
        end
        MetaCommentTurn.settle_cut_off
      end

      # Replies nobody knows to be out although the comments were read since, by
      # a refresh that began after them: a person has to look. Those of the AI,
      # and those of a person that keep it from answering the same shopper.
      def self.give_up_on_unknown
        turns = MetaCommentTurn.where(state: 'unknown').joins(thread: :source).includes(:thread)
                               .where('inclamo_meta_comment_threads.owner_revision = inclamo_meta_comment_turns.thread_revision')
        read_since(turns).each { |turn| ThreadOwnership.hand_over(turn.thread, reason: 'outcome_unknown') }

        asked = MetaCommentThread.where(owner: 'ai', account_id: Comments.ai_connections.select(:account_id),
                                        id: MetaComment.waiting.select(:thread_id))
        replies = MetaCommentAction.where(kind: 'reply', state: %w[sending unknown]).joins(comment: { thread: :source }).merge(asked)
        threads = MetaCommentThread.where(id: read_since(replies).select('inclamo_meta_comments.thread_id'))
        threads.select(&:doubt_open?).each { |thread| ThreadOwnership.hand_over(thread, reason: 'outcome_unknown') }
      end

      # Of rows that are joined with their source.
      def self.read_since(rows)
        rows.where(inclamo_meta_comment_sources: { refresh_problem: nil })
            .where("inclamo_meta_comment_sources.refreshed_at > #{rows.table_name}.updated_at + make_interval(secs => ?)", CommentRefresh::TIME_LIMIT)
      end
      private_class_method :read_since

      # When the next reply of the account is due, or nil.
      def self.next_at(account_id)
        MetaCommentTurn.of_account(account_id).where(state: 'waiting').minimum(:due_at)
      end

      def initialize(account_id)
        @account_id = account_id
        @limits = CommentLimits.current
      end

      # Whatever does not go now has ended, is a draft, or is due later, so none
      # is met twice.
      def call
        while (turn = ApplicationRecord.uncached { due.first })
          next unless still_true?(turn) && claim(turn)

          send_out(turn)
          return true
        end
        false
      end

      private

      def due
        turns = MetaCommentTurn.of_account(@account_id).where(state: 'waiting').order(:id)
        due = turns.where(due_at: ..Time.current)
        # Those without a time have waited for the limits to be set.
        @limits ? due.or(turns.where(due_at: nil)) : due
      end

      # A reply may have waited for hours: the price it names may be another now,
      # or the size sold out. One that says nothing of the kind needs no word of
      # the store, which is asked before anything is locked.
      def still_true?(turn)
        sure = ->(facts) { SureText.sure?(turn.text, facts, turn.language) }
        return true if sure.call(PostFacts.new) || sure.call(PostFacts.of(turn.thread.post))

        turn.thread.with_lock { turn.finish('stale', 'product_changed') if turn.reload.state == 'waiting' }
        false
      end

      # Takes the turn and its place among the limits in one write, or leaves it
      # waiting. Whoever takes the thread over is either before this, and nothing
      # is sent, or after it.
      def claim(turn)
        taken = CommentLimits.alone(@account_id) do
          turn.thread.with_lock do
            next false unless turn.reload.state == 'waiting' && may_go?(turn)

            wait = wait_of(turn)
            next wait.tap { turn.update!(due_at: wait.until, problem: wait.problem) } if wait

            turn.update!(state: 'sending', due_at: Time.current, problem: nil)
          end
        end
        return taken unless taken.is_a?(CommentLimits::Wait)

        hold_back(turn, taken)
        false
      end

      # What it has to wait for, or nil. Meta may have said to another reply of
      # the source, before this one was decided, that it takes no more for now.
      def wait_of(turn)
        return CommentLimits::Wait.new(problem: 'limits_not_set') unless @limits

        refused = of_source(turn).where(state: 'waiting', problem: 'rate_limited', due_at: Time.current..).maximum(:due_at)
        @limits.wait_for(turn.thread) || (CommentLimits::Wait.new(until: refused, problem: 'rate_limited') if refused)
      end

      def may_go?(turn)
        return false unless CommentTurns.current?(turn)
        return !turn.finish('cancelled', 'comments_off') unless turn.thread.source.wanted?
        return true if turn.thread.source.every_mode[turn.category] == 'automatic'

        turn.update!(state: 'draft', due_at: nil, problem: nil)
        false
      end

      # All that the same limit keeps back say so, and none of them is looked at
      # before it is over.
      def hold_back(turn, wait)
        others = wait.problem == 'rate_limited' ? of_source(turn) : MetaCommentTurn.of_account(@account_id)
        others = others.where(thread_id: MetaCommentThread.where(post_id: turn.thread.post_id).select(:id)) if wait.post_only
        put_off(others, wait.problem, wait.until)
      end

      def of_source(turn)
        MetaCommentTurn.where(thread_id: MetaCommentThread.where(meta_comment_source_id: turn.thread.meta_comment_source_id).select(:id))
      end

      # Whoever is at one of the turns now is not waited for: it is looked at
      # again when it is due.
      def put_off(turns, problem, time)
        due = turns.where(state: 'waiting', due_at: ..(time || Time.current)).lock('FOR UPDATE SKIP LOCKED')
        # rubocop:disable Rails/SkipsModelValidations
        MetaCommentTurn.where(id: due.select(:id)).update_all(due_at: time, problem: problem, updated_at: Time.current)
        # rubocop:enable Rails/SkipsModelValidations
      end

      def send_out(turn)
        actions = CommentActions.new(turn.comment, user: nil, deadline: Deadline.new(TIME_LIMIT))
        actions.reply(AiMarker.add(turn.text, turn.language), "turn-#{turn.uuid}", seen: seen(turn), turn: turn)
        turn.settle
      rescue CommentActions::Refused => e
        return try_again(turn, e.code) if PASSING.include?(e.code)

        # The inbox has another Page or Instagram account now.
        turn.settle(e.code == :not_found ? :permission_missing : e.code)
      end

      # The newest comment of the store that the AI knew of.
      def seen(turn)
        turn.thread.comments.where(kind: 'store', created_at: ..turn.created_at).maximum(:id).to_i
      end

      # When Meta takes no more, it takes none from the whole source.
      def try_again(turn, problem)
        since = turn.action&.created_at || Time.current
        time = Time.current + (Time.current - since).clamp(AGAIN_AFTER)
        turn.thread.with_lock { turn.update!(state: 'waiting', due_at: time, problem: problem) if turn.reload.state == 'sending' }
        put_off(of_source(turn), problem, time) if problem == :rate_limited
      end
    end
  end
end
