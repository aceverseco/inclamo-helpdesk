# frozen_string_literal: true

module Inclamo
  module Meta
    # Who answers a shopper's comments (capability meta-comment-handoff): the
    # AI, the team, or one person who took the thread over. A change of the
    # owner stops what the AI has not sent yet, for good: the thread's revision
    # goes up, and what was prepared before it is never sent. A reply that is at
    # Meta already cannot be called back and ends as Meta says. Answering by
    # hand, and approving or rejecting a draft, change no owner.
    #
    # The lock of the thread keeps a change apart from an approval or a sending
    # that begins at the same moment.
    module ThreadOwnership
      module_function

      # From the AI, the team or a colleague.
      def take(thread, user)
        change(thread, 'taken_over') { { owner: 'person', assignee_id: user.id } unless thread.owner == 'person' && thread.assignee_id == user.id }
      end

      # From the AI alone: a thread that a person has taken meanwhile stays theirs.
      def hand_over(thread, reason:, urgent: false)
        change(thread, reason) { { owner: 'team', handoff_reason: reason, urgent: urgent } if thread.ai? }
      end

      def return_to_ai(thread)
        change(thread, 'returned_to_ai') { { owner: 'ai' } unless thread.ai? }
      end

      # Meta names the author of a comment only now, and the thread of the
      # comment goes into the author's: with its turns, and still to whoever has
      # taken it. The AI has to look at both together, so what it has not sent
      # in either is stale.
      def merge(from, into)
        [from, into].each { |thread| thread.with_lock { end_unsent(thread, 'stale', 'thread_merged') } }
        from.turns.update_all(thread_id: into.id) # rubocop:disable Rails/SkipsModelValidations
        change(into, 'thread_merged') { from.slice(:owner, :assignee_id, :handoff_reason, :urgent) if into.ai? && !from.ai? }
      end

      # The block says what the owner becomes, or nil to leave everything as it
      # is. Answers whether something has changed.
      def change(thread, reason)
        thread.with_lock do
          to = yield
          next false unless to

          thread.update!(assignee_id: nil, handoff_reason: nil, urgent: false, **to.symbolize_keys,
                         owner_revision: thread.owner_revision + 1, owned_since: Time.current)
          end_unsent(thread, 'cancelled', reason)
          true
        end
      end
      private_class_method :change

      def end_unsent(thread, state, reason)
        ApplicationRecord.uncached { thread.turns.unsent.each { |turn| turn.finish(state, reason) } }
      end
      private_class_method :end_unsent
    end
  end
end
