# frozen_string_literal: true

module Inclamo
  module Comments
    # The AI agent in the comments (capability social-comments,
    # docs/ai-connector.md §5.6). The agent proposes, the helpdesk decides:
    #
    #   Turns       which comments the agent gets, and whose the conversation is after
    #   Decision    what becomes of an action it proposes, the only way out for it
    #   Policy, Topics, Guard, Pace, Stops   what Decision asks
    #   Carrier     does it, through the services a person's action uses
    #   Publication writes a public reply of the agent, with the AI marker
    #   Notes       the agent's notes, which go with a deleted comment
    #   Outcome     what followed on the platform
    #   Drafts      what a person makes of a draft
    #   DraftSent   tells the agent of a private one a person sent
    #   Switch      the store's "AI answers comments"
    module Agent
      # What a message that began as the agent's says of itself, in its content_attributes.
      MESSAGE_ATTRIBUTE = 'inclamo_comment'

      # An action the agent may not do: `reason` is a code of docs/ai-connector.md
      # §5.6, `limit` the limit it met.
      class Refused < StandardError
        attr_reader :reason, :limit

        def initialize(reason, limit: nil)
          super(reason.to_s)
          @reason = reason.to_s
          @limit = limit
        end
      end

      # A call that is not answered with an outcome at all.
      class NotTaken < StandardError
        attr_reader :code, :http_status, :extra

        def initialize(code, http_status, **extra)
          super(code.to_s)
          @code = code
          @http_status = http_status
          @extra = extra
        end

        def self.not_pending(status)
          new(:conversation_not_pending, :conflict, status: status)
        end

        def self.comment_deleted
          new(:comment_deleted, :gone)
        end

        def self.no_comment
          new(:no_comment, :not_found)
        end

        def self.invalid_request
          new(:invalid_request, :unprocessable_entity)
        end

        def self.platform_unavailable
          new(:platform_unavailable, :bad_gateway)
        end
      end

      module_function

      def on?(account_id)
        Inclamo::CommentAgent.on_for(account_id).present?
      end

      # The bot the agent writes and acts as, or nil when none is connected.
      def bot(account_id)
        Inclamo::AiConnection.active_for(account_id)&.agent_bot
      end

      # The proposal whose public reply this message is, a reply of the agent or a
      # draft a person sent, or nil (ReplyService publishes nothing else without a
      # person behind it).
      def decision_on(message)
        Inclamo::CommentProposal.find_by(message_id: message.id)
      end

      # Who the message of a finished action is from: the person, else the agent.
      def sender_of(action)
        action.user || (bot(action.account_id) if proposal_of(action))
      end

      # What the action's message says of itself beside the comment's ids.
      def message_attributes(action)
        proposal = proposal_of(action)
        proposal ? attributes_of(proposal) : {}
      end

      def attributes_of(proposal)
        { MESSAGE_ATTRIBUTE => mark_of(proposal) }
      end

      # A private message stands in another conversation, so the mark names the one
      # of the comment, by the id every call of the agent takes.
      def mark_of(proposal)
        { 'action_id' => proposal.id.to_s, 'from_draft' => proposal.from_draft?, 'conversation_id' => proposal.comment.thread&.conversation&.display_id }
      end

      # The proposal an action carries out: named by it once it is done, or by the
      # message of a public reply; before that, the one on its way for the same
      # comment and the same person, or without one.
      def proposal_of(action)
        proposals = Inclamo::CommentProposal.where(comment_id: action.comment_id)
        proposals.find_by(comment_action_id: action.id) || (proposals.find_by(message_id: action.message_id) if action.message_id) ||
          (proposals.taken.private_ones.find_by(decided_by_id: action.user_id) if action.private_message?)
      end

      # Chatwoot words the change of a conversation's status by who is at work.
      def as(actor)
        before = Current.user
        Current.user = actor || before
        yield
      ensure
        Current.user = before
      end
    end
  end
end
