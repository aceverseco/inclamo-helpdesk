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
        # Withdrawn for one of these, the comment still wants its answer.
        FOR_THE_TEAM = %w[paused switched_off mode_changed comment_edited].freeze

        # Whether the platform takes the words with the marker they will end with.
        def self.too_long?(comment, words, language)
          rules = comment.platform_rules
          rules.reply_text_refusal(rules.public_text(comment, Marker.add(words, language))).present?
        end

        def initialize(proposal)
          @proposal = proposal
          @comment = proposal.comment
        end

        # What everybody will read.
        def text
          Marker.add(words, @proposal.language)
        end

        # An automatic reply's moment has come. What changed since it was taken
        # counts: a comment gone, hidden or answered meanwhile gets none, and one
        # that needs a person now is the team's. A moment too near to the last
        # reply that left, as after the workers stood still, is moved.
        def publish!
          reason = locked do
            next unless @proposal.taken? && @proposal.message_id.nil?

            found = obsolete
            next found if found && @proposal.update!(state: 'withdrawn', reason: found)

            moment = free_at
            next wait_until!(moment) if moment.future?

            @proposal.publish_at = Time.current
            write!(Agent.bot(@proposal.account_id))
          end
          Turns.back_to_team!(@proposal) if FOR_THE_TEAM.include?(reason)
        end

        # The message, from the person or from the agent. The caller holds the
        # proposal's lock.
        def write!(sender)
          raise NotAllowed, :text_missing if words.blank?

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
            @proposal.update!(message: message, text_digest: Pace.digest(words))
          end
          message
        end

        private

        # In the order of Turns, then the proposal: nobody takes the conversation,
        # and no other reply of the account leaves, before this one is settled.
        def locked
          @comment.comment_account.with_lock do
            Conversation.lock.find_by(id: @comment.reload.thread&.conversation_id)
            @proposal.with_lock { yield }
          end
        end

        def words
          @proposal.sent_text || @proposal.proposed_text
        end

        def obsolete
          return 'comment_deleted' if @comment.deleted_on_platform? || @comment.thread&.conversation.nil? || words.blank?
          return 'comment_hidden' if @comment.hidden? || @comment.platform_rules.under_hidden?(@comment)
          return 'answered' if @comment.reply_external_id.present? || @comment.actions.public_replies.where.not(outcome: 'refused').exists?
          return 'switched_off' unless Agent.on?(@proposal.account_id)
          return 'paused' if Stops.pause_of(@comment.comment_account)

          needs_a_person
        end

        # It was decided for other words of the comment, or by a mode the store has
        # changed since, or somebody is at work in the conversation.
        def needs_a_person
          return 'comment_edited' if @comment.edited_at && @comment.edited_at > @proposal.created_at
          return 'mode_changed' unless Policy.by_itself?(Policy.modes(@comment), @proposal.action)

          'taken_over' if Turns.with_a_person?(@comment)
        end

        # When the account's next reply may leave: some time after the last one
        # that did, a draft a person sent included.
        def free_at
          (Pace.left_at(@comment.comment_account) || Time.zone.at(0)) + Pace::APART
        end

        def wait_until!(moment)
          @proposal.update!(publish_at: moment)
          PublishReplyJob.set(wait_until: moment).perform_later(@proposal.id)
        end
      end
    end
  end
end
