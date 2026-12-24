# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # Which comments the agent gets, and whose a conversation is afterwards
      # (capability social-comments). A comment gets a turn as it is received, or
      # goes to the team without one: while the switch is off, above a ceiling and
      # when it holds no words. Only a conversation with a turn is Pending.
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
        # Why a comment without words gets no turn: the agent sees no picture, and
        # a photo of something broken must not be taken for praise.
        NO_TEXT = 'no_text'
        # Refusals after which a person has to look: what the store keeps for the
        # team, and what met a limit.
        FOR_THE_TEAM = %w[team_only topic_off limit paused].freeze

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
          comment.proposals.draft.replies.withdraw!('answered')
          conversation = comment.thread&.conversation
          to_team!(conversation) if conversation&.pending?
        end

        # --- the agent's calls --------------------------------------------------

        # The newest comment that waits for the agent and its turn: comments may
        # come out of order, so a newer one may be done with. Raises NotTaken when
        # there is none, or when its author has deleted it.
        def waiting!(conversation)
          turns = of(conversation)
          turn = newest(turns.waiting)
          raise NotTaken.comment_deleted if (turn || newest(turns))&.comment&.deleted_on_platform?
          raise NotTaken.no_comment unless turn && conversation.reload.pending?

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

        # A person changed whose the conversation is or what state it is in, or
        # answered there: no reply of the agent's that waits for its moment leaves
        # any more, however the conversation stands by then. A draft they decide
        # about takes nothing (decided!).
        def taken_by_person!(conversation)
          thread = Mapping.thread_for(conversation)
          return unless thread

          Inclamo::CommentProposal.where(comment_id: thread.comments.select(:id)).taken.automatic.replies.where(message_id: nil).withdraw!('taken_over')
        end

        # Whether somebody else has the conversation now: it is open, and it was not
        # the comment's own turn that left it so.
        def with_a_person?(comment)
          conversation = comment.thread&.conversation
          return false if conversation.nil? || conversation.pending? || conversation.resolved?

          turn = Inclamo::CommentTurn.find_by(comment_id: comment.id)
          !(turn&.finished? && turn.result == OPEN)
        end

        # --- after a person decided about a draft -------------------------------

        # Resolved once nothing waits: no other draft, none on its way, and no
        # later comment, which is with the team.
        def decided!(proposal)
          thread = proposal.comment.thread
          Conversation.transaction do
            conversation = Conversation.lock.find_by(id: thread&.conversation_id)
            by_rule(conversation, &:resolved!) if conversation&.open? && !waits?(thread) && !written_after?(proposal.comment)
          end
        end

        # The comment cannot be answered any more: its drafts and its turn go with
        # it, and a conversation that held nothing else is resolved. The agent's
        # notes lose their words when its author deleted it, or when somebody
        # deleted its message in the helpdesk (`words_gone`).
        def comment_gone!(comment, words_gone: comment.deleted_by_author?)
          drafts = comment.proposals.draft.to_a
          comment.proposals.draft.withdraw!('comment_deleted')
          comment.proposals.forget_texts!
          Notes.forget!(comment) if words_gone
          turn = Inclamo::CommentTurn.waiting.find_by(comment_id: comment.id)
          conversation = comment.thread&.conversation
          return unless conversation

          finish!(conversation, comment.id) if turn
          decided!(drafts.first) if drafts.any?
        end

        # The conversation of these comments is deleted: nothing of the agent's waits
        # any more, or it would come out under the person's next comment. A reply
        # that has left settles itself (Outcome).
        def conversation_gone!(comment_ids)
          proposals = Inclamo::CommentProposal.where(comment_id: comment_ids)
          proposals.draft.or(proposals.taken.replies).withdraw!('comment_deleted')
          proposals.forget_texts!
          Inclamo::CommentTurn.waiting.where(comment_id: comment_ids).find_each { |turn| turn.finish!(nil) }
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
          Conversation.where(account_id: account_id, inbox_id: inboxes, status: :pending).find_each { |one| by_rule(one, &:bot_handoff!) }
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
            # Turned off since it was read above.
            next false unless agent.enabled && agent.agent_bot_id == connection.agent_bot_id

            passed = passed_over(comment)
            now = Time.current
            Inclamo::CommentTurn.create!(account_id: comment.account_id, comment: comment, state: passed ? 'passed' : 'open', result: passed, begun_at: now,
                                         due_at: (now + Inclamo::CommentTurn::BEGINS_WITHIN unless passed))
            passed.nil?
          end
        end

        # Why this comment gets no turn, written down for the store; or nil. A pause
        # is no reason: it holds back public replies only (Decision).
        def passed_over(comment)
          return NO_TEXT if comment.text.blank?

          ceiling = Stops.reached(comment.account_id)
          Stops.passed!(comment.account_id, ceiling) if ceiling
          ceiling&.kind
        end

        # Under the conversation's lock. Every turn up to this comment ends; when
        # the team gets the conversation, the later ones do too.
        def settle(conversation, turn)
          turns = of(conversation).waiting.to_a
          ended = turns.select { |one| (one.comment.written_at <=> turn.comment.written_at).to_i <= 0 } | [turn]
          status = status_after(turn.comment.thread, ended.map(&:comment), later: (turns - ended).any?)
          (status == OPEN ? turns | ended : ended).each { |one| one.finish!(status) }
          to_team!(conversation) if status == OPEN
          by_rule(conversation, &:resolved!) if status == RESOLVED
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

        # Nothing was done with one of the comments, or what was done leaves something
        # for a person: a scam is shown to the team, personal data still stands in
        # public or was hidden without a word to the person, and a comment met a
        # limit. What was done with one comment answers for no other one.
        def team_needed?(comments)
          comments = comments.reject(&:deleted_on_platform?)
          return false if comments.empty?

          proposals = Inclamo::CommentProposal.where(comment_id: comments.map(&:id)).to_a
          done, others = proposals.partition { |one| Inclamo::CommentProposal::OUT.include?(one.state) }
          (comments.map(&:id) - done.map(&:comment_id)).any? || done.any?(&:unknown?) || others.any? { |one| FOR_THE_TEAM.include?(one.reason) } ||
            done.any? { |one| one.category == 'scam' } || exposed?(comments, proposals, done)
        end

        # Personal data, also when hiding it was refused.
        def exposed?(comments, proposals, done)
          named = proposals.select { |one| one.category == 'personal_data' }.map(&:comment_id)
          named.any? && (done.none?(&:private?) || comments.any? { |one| !one.hidden? && named.include?(one.id) })
        end

        # Chatwoot's own hand-over, without its event: the callers are inside a
        # transaction.
        def to_team!(conversation)
          by_rule(conversation) { conversation.pending? ? conversation.bot_handoff!(dispatch_event: false) : conversation.open! }
        end

        # Changes the conversation by the rules here, whoever's call that follows
        # from: nobody takes it over by that (Custom::Concerns::Conversation).
        def by_rule(conversation)
          conversation.inclamo_by_rule = true
          yield conversation
        ensure
          conversation.inclamo_by_rule = false
        end

        def of(conversation)
          thread = Mapping.thread_for(conversation)
          thread ? Inclamo::CommentTurn.of_thread(thread).includes(:comment) : Inclamo::CommentTurn.none
        end

        def newest(turns)
          turns.order('inclamo_comments.written_at DESC, inclamo_comments.id DESC').first
        end

        # Somebody else has the conversation, so the turn is over whatever came of
        # it, and no reply of it that waits for its moment leaves.
        def taken_over(conversation, turn)
          status = conversation.snoozed? ? OPEN : conversation.status
          return status unless turn.open?

          turn.comment.proposals.taken.replies.where(message_id: nil).withdraw!('taken_over')
          turn.finish!(status)
          status
        end

        private_class_method :begin!, :passed_over, :settle, :status_after, :waits?, :written_after?, :team_needed?, :exposed?, :to_team!, :by_rule, :of, :newest, :taken_over
      end
    end
  end
end
