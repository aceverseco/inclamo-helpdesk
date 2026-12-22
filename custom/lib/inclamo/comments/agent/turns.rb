# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # Which comments the agent gets, and whose a conversation is afterwards
      # (capability social-comments). A comment gets a turn as it is received, or
      # goes to the team without one: while the switch is off, above a ceiling and
      # while a platform objects. Only a conversation with a turn is Pending.
      #
      # The agent says when its turn is over (finish!), also after several
      # actions; one that never says so is settled by SettleJob. No action moves
      # the conversation by itself.
      #
      # Locks are taken in one order everywhere: the comment account, the store's
      # Inclamo::CommentAgent, the conversation.
      module Turns
        OPEN = 'open'
        RESOLVED = 'resolved'
        PENDING = 'pending'
        # Refusals after which a person has to look.
        FOR_THE_TEAM = %w[limit paused].freeze

        module_function

        # A person's comment was written down and its message is about to be: the
        # conversation is made ready for it. Chatwoot makes a new conversation of
        # an inbox with a bot Pending, and a resolved one after its next message;
        # one the team has open stays with the team, without a turn.
        def admit!(comment)
          conversation = comment.thread.conversation
          return unless conversation.pending? || (conversation.resolved? && conversation.inbox.active_bot?)

          to_team!(conversation) unless begin!(comment, conversation)
        end

        # The store answered the comment in the platform's own app: the agent
        # steps back, as it does for a person's reply here.
        def team_answered!(comment)
          comment.proposals.draft.replies.update_all(state: 'withdrawn', reason: 'answered', updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
          conversation = comment.thread&.conversation
          to_team!(conversation) if conversation&.pending?
        end

        # --- the agent's calls --------------------------------------------------

        # The comment that waits for the agent and its turn. Raises NotTaken when
        # there is none, or when its author has deleted it.
        def waiting!(conversation)
          turn = newest(of(conversation))
          raise NotTaken.comment_deleted if turn&.comment&.deleted_on_platform?
          raise NotTaken.no_comment unless turn&.open? && conversation.reload.pending?

          turn
        end

        # The turn of the comment the agent names. Raises NotTaken when the
        # conversation or the comment is not the agent's.
        def of_comment!(conversation, comment_id)
          turn = of(conversation).find_by(comment_id: comment_id)
          raise NotTaken.comment_deleted if turn&.comment&.deleted_on_platform?
          raise NotTaken.not_pending(conversation.status) unless conversation.reload.pending?
          raise NotTaken.no_comment unless turn&.open?

          turn
        end

        # The turn is over; answers whose the conversation is now. The comments
        # the person wrote before this one were part of its turn. Asked again, it
        # answers how the conversation stands.
        def finish!(conversation, comment_id)
          turn = of(conversation).find_by(comment_id: comment_id)
          raise NotTaken.no_comment unless turn

          handed_over = false
          status = Conversation.transaction do
            locked = Conversation.lock.find(conversation.id)
            next taken_over(locked, turn.reload) unless locked.pending?
            next PENDING unless turn.reload.open?

            settle(locked, turn).tap { |settled| handed_over = settled == OPEN }
          end
          conversation.reload.dispatch_bot_handoff_event if handed_over
          status
        end

        # --- after a person decided about a draft -------------------------------

        # Resolved once nothing waits: no other draft, none on its way, and no
        # later comment, which is with the team.
        def decided!(proposal)
          thread = proposal.comment.thread
          Conversation.transaction do
            conversation = Conversation.lock.find_by(id: thread&.conversation_id)
            conversation.resolved! if conversation&.open? && !waits?(thread) && !written_after?(proposal.comment)
          end
        end

        # The comment cannot be answered any more: its drafts and its turn go with
        # it, and a conversation that held nothing else is resolved.
        def comment_gone!(comment)
          drafts = comment.proposals.draft.to_a
          comment.proposals.draft.update_all(state: 'withdrawn', reason: 'comment_deleted', updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
          comment.proposals.forget_texts!
          turn = Inclamo::CommentTurn.waiting.find_by(comment_id: comment.id)
          conversation = comment.thread&.conversation
          return unless conversation

          finish!(conversation, comment.id) if turn
          decided!(drafts.first) if drafts.any?
        end

        # Something of the agent's did not come out: the team has the conversation.
        def back_to_team!(proposal)
          Conversation.transaction do
            conversation = Conversation.lock.find_by(id: proposal.comment.thread&.conversation_id)
            to_team!(conversation) if conversation && !conversation.open?
          end
        end

        # --- the switch and the clock -------------------------------------------

        # The switch was turned off: what the agent had is the team's.
        def hand_over_all!(account_id)
          Inclamo::CommentTurn.waiting.where(account_id: account_id).find_each { |turn| turn.finish!(OPEN) }
          inboxes = Inclamo::CommentAccount.where(account_id: account_id).where.not(inbox_id: nil).select(:inbox_id)
          Conversation.where(account_id: account_id, inbox_id: inboxes, status: :pending).find_each(&:bot_handoff!)
        end

        # Turns nobody finished in time.
        def settle_overdue!
          Inclamo::CommentTurn.overdue.includes(comment: { thread: :conversation }).find_each do |turn|
            conversation = turn.comment.thread&.conversation
            next turn.finish!(nil) unless conversation

            Agent.as(Agent.bot(turn.account_id)) { finish!(conversation, turn.comment_id) }
          rescue StandardError => e
            Rails.logger.error("[inclamo comments] turn #{turn.id} could not be settled: #{e.class.name}")
          end
        end

        # --- inside -------------------------------------------------------------

        def begin!(comment, conversation)
          connection = Inclamo::AiConnection.active_for(comment.account_id)
          agent = Inclamo::CommentAgent.on_for(comment.account_id, connection: connection)
          return false unless agent && connection.covers?(conversation.inbox_id)

          agent.with_lock do
            passed = passed_over(comment)
            now = Time.current
            Inclamo::CommentTurn.create!(account_id: comment.account_id, comment: comment, state: passed ? 'passed' : 'open', result: passed, begun_at: now,
                                         due_at: (now + Inclamo::CommentTurn::BEGINS_WITHIN unless passed))
            passed.nil?
          end
        end

        # Why this comment gets no turn, written down for the store; or nil.
        def passed_over(comment)
          pause = Stops.pause_of(comment.comment_account)
          ceiling = Stops.reached(comment.account_id) unless pause
          Stops.passed_by_pause!(pause) if pause
          Stops.passed!(comment.account_id, ceiling) if ceiling
          (pause || ceiling)&.kind
        end

        # Under the conversation's lock. Every turn up to this comment ends; when
        # the team gets the conversation, the later ones do too.
        def settle(conversation, turn)
          turns = of(conversation).waiting.to_a
          ended = turns.select { |one| (one.comment.written_at <=> turn.comment.written_at).to_i <= 0 } | [turn]
          status = status_after(turn.comment.thread, ended.map(&:comment), later: (turns - ended).any?)
          (status == OPEN ? turns | ended : ended).each { |one| one.finish!(status) }
          to_team!(conversation) if status == OPEN
          conversation.resolved! if status == RESOLVED
          status
        end

        def status_after(thread, comments, later:)
          return OPEN if waits?(thread) || team_needed?(comments)

          later ? PENDING : RESOLVED
        end

        def waits?(thread)
          Inclamo::CommentProposal.of_thread(thread).draft.exists? ||
            Inclamo::CommentProposal.of_thread(thread).taken.decided.exists?
        end

        def written_after?(comment)
          comment.thread.comments.received.present_on_platform.where('written_at > ?', comment.written_at).exists?
        end

        # Nothing was done, or what was done leaves something for a person: a scam
        # is shown to the team, personal data still stands in public or was hidden
        # without a word to the person, and a comment met a limit.
        def team_needed?(comments)
          comments = comments.reject(&:deleted_on_platform?)
          return false if comments.empty?

          proposals = Inclamo::CommentProposal.where(comment_id: comments.map(&:id)).to_a
          done, others = proposals.partition { |one| Inclamo::CommentProposal::OUT.include?(one.state) }
          done.empty? || done.any?(&:unknown?) || others.any? { |one| FOR_THE_TEAM.include?(one.reason) } ||
            done.any? { |one| one.category == 'scam' } || exposed?(comments, done)
        end

        def exposed?(comments, done)
          personal = done.select { |one| one.category == 'personal_data' }
          personal.any? && (personal.none?(&:private?) || comments.any? { |one| !one.hidden? && personal.any? { |it| it.comment_id == one.id } })
        end

        # Chatwoot's own hand-over, without its event: the callers are inside a
        # transaction.
        def to_team!(conversation)
          conversation.pending? ? conversation.bot_handoff!(dispatch_event: false) : conversation.open!
        end

        def of(conversation)
          thread = Mapping.thread_for(conversation)
          thread ? Inclamo::CommentTurn.of_thread(thread).includes(:comment) : Inclamo::CommentTurn.none
        end

        def newest(turns)
          turns.order('inclamo_comments.written_at DESC, inclamo_comments.id DESC').first
        end

        # Somebody else has the conversation, so the turn is over whatever came of it.
        def taken_over(conversation, turn)
          status = conversation.snoozed? ? OPEN : conversation.status
          turn.finish!(status) if turn.open?
          status
        end

        private_class_method :begin!, :passed_over, :settle, :status_after, :waits?, :written_after?, :team_needed?, :exposed?, :to_team!, :of, :newest, :taken_over
      end
    end
  end
end
