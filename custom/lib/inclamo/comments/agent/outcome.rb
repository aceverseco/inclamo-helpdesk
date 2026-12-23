# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # What followed on the platform (capability social-comments). A public reply
      # is published by a job after the decision, and may be settled much later: by
      # a person's Retry, or by a poll that finds it under the post.
      module Outcome
        # The platform's answer was lost; it may be publishing the reply still
        # (ReplyService#still_open!).
        UNKNOWN = %w[outcome_unknown outcome_open].freeze

        module_function

        # A public reply is on the platform (Inclamo::CommentAction).
        def published(action)
          proposal = Inclamo::CommentProposal.find_by(message_id: action.message_id) if action.message_id
          return answered_by_person(action) unless proposal

          proposal.update!(state: 'done', reason: nil, comment_action: action)
          Agent.as(proposal.decided_by || Agent.bot(proposal.account_id)) { Turns.decided!(proposal) } if proposal.from_draft?
        end

        # A message was not published (ReplyService): its reason is on it, and the
        # team has the conversation, where it may be tried again.
        def not_published(message, code)
          proposal = Inclamo::CommentProposal.find_by(message_id: message.id)
          return unless proposal

          unknown = UNKNOWN.include?(code)
          proposal.update!(state: unknown ? 'unknown' : 'failed', reason: unknown ? 'outcome_unknown' : code)
          Agent.as(Agent.bot(proposal.account_id)) { Turns.back_to_team!(proposal) }
        end

        # A person answered in words of their own, so nobody needs the agent's.
        # That is no approval of its draft either, and counts as none (Earned).
        def answered_by_person(action)
          Inclamo::CommentProposal.draft.replies.where(comment_id: action.comment_id)
                                  .update_all(state: 'rejected', reason: 'answered', decided_by_id: action.user_id, decided_at: Time.current, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
        end
        private_class_method :answered_by_person
      end
    end
  end
end
