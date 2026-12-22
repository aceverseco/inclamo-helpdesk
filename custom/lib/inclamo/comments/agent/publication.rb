# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # A public reply that began as the agent's, as a message of the comment's
      # conversation: with the AI marker, under the comment it answers, from the
      # agent or from the person who sent the draft. Chatwoot's send job then
      # publishes it through ReplyService like any reply of the team, and Outcome
      # hears how that ended.
      class Publication
        def initialize(proposal)
          @proposal = proposal
          @comment = proposal.comment
        end

        # What everybody will read.
        def text
          Marker.add(@proposal.sent_text || @proposal.proposed_text, @proposal.language)
        end

        # An automatic reply's moment has come. What changed since it was taken
        # counts: a comment gone, hidden or answered meanwhile gets none.
        def publish!
          reason = @proposal.with_lock do
            next unless @proposal.taken? && @proposal.message_id.nil?

            obsolete.tap { |found| found ? @proposal.update!(state: 'withdrawn', reason: found) : write!(Agent.bot(@proposal.account_id)) }
          end
          Turns.back_to_team!(@proposal) if %w[paused switched_off].include?(reason)
        end

        # The message, from the person or from the agent. The caller holds the
        # proposal's lock.
        def write!(sender)
          conversation = @comment.thread.conversation
          message = conversation.messages.new(
            account_id: conversation.account_id, inbox_id: conversation.inbox_id, message_type: :outgoing, sender: sender, content: text,
            content_attributes: { Mapping::COMMENT_ATTRIBUTE => @comment.id, 'in_reply_to' => @comment.message_id }.merge(Agent.attributes_of(@proposal))
          )
          # The text is what was decided: Chatwoot's Liquid placeholders are not filled in.
          message.define_singleton_method(:liquid_content_processed?) { true }
          # The send job runs after the commit and finds the proposal by its message.
          @proposal.transaction do
            message.save!
            @proposal.update!(message: message, text_digest: Pace.digest(@proposal.sent_text || @proposal.proposed_text))
          end
          message
        end

        private

        def obsolete
          return 'comment_deleted' if @comment.deleted_on_platform? || @comment.thread&.conversation.nil?
          return 'comment_hidden' if @comment.hidden?
          return 'answered' if @comment.reply_external_id.present? || @comment.actions.public_replies.where.not(outcome: 'refused').exists?
          return 'switched_off' unless Agent.on?(@proposal.account_id)

          'paused' if Stops.pause_of(@comment.comment_account)
        end
      end
    end
  end
end
