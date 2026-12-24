# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # What a member of the inbox makes of a draft of the agent: sends it as it
      # is, sends it edited, or rejects it (capability social-comments). The first
      # decision holds; of two people at once the second hears that it is decided.
      #
      # The words stay the agent's work, so an edited text ends with the marker
      # too and may hold no link, contact or order number: such a reply is a
      # person's own to type. No limit of the agent's pace holds a person back.
      class Drafts
        # Refused by the platform or the store before anything left: the draft waits on.
        KEPT = 'draft'

        # Why the draft cannot be sent now, or nil.
        def self.refusal(proposal)
          comment = proposal.comment
          return 'comment_deleted' if comment.deleted_on_platform? || comment.thread&.conversation.nil?
          return 'comment_hidden' if proposal.reply? && comment.hidden?

          reason = comment.platform_rules.refusal(proposal.kind, comment)&.to_s
          reason unless Carrier::DONE_BEFORE.include?(reason)
        end

        def initialize(proposal, user)
          @proposal = proposal
          @user = user
        end

        # `text` is the edited one, or nil. Raises NotAllowed when nothing was sent.
        def send_out!(text = nil)
          text = edited(text)
          claim! do
            reason = self.class.refusal(@proposal)
            raise NotAllowed, reason if reason
            raise NotAllowed, :text_too_long if @proposal.reply? && Publication.too_long?(@proposal.comment, text || @proposal.proposed_text, @proposal.language)

            @proposal.update!(state: 'taken', sent_text: text || @proposal.proposed_text, edited: text.present?, publish_at: (Time.current if @proposal.reply?),
                              reason: nil, **by_person)
            Publication.new(@proposal).write!(@user) if @proposal.reply?
          end
          carry_out! unless @proposal.reply?
          @proposal
        end

        def reject!
          claim! { @proposal.update!(state: 'rejected', **by_person) }
          Turns.decided!(@proposal)
          @proposal
        end

        private

        def claim!
          @proposal.with_lock do
            raise NotAllowed, :comment_deleted if @proposal.withdrawn? && @proposal.reason == 'comment_deleted'
            raise NotAllowed.new(:draft_decided, http_status: :conflict) unless @proposal.draft?

            yield
          end
        end

        def by_person
          { decided_by: @user, decided_at: Time.current }
        end

        # The edited text without a marker of its own, plain as it will be read, or
        # nil when it says the same. A product's message may have had none.
        def edited(text)
          return if text.nil? || Marker.remove(text).squish == @proposal.proposed_text.to_s.squish
          raise NotAllowed, :text_not_taken unless @proposal.reply? || @proposal.private?
          raise NotAllowed, :text_too_long if text.length > Request::TEXT_LIMIT

          text = Marker.remove(PlainText.of(text))
          raise NotAllowed, :text_missing if text.blank?

          reason = Guard.refusal(text)
          raise NotAllowed, reason if reason

          text
        end

        # A private message, a hide or a like. What the platform or the store
        # refused leaves the draft as it was; a message that may have been
        # delivered does not.
        def carry_out!
          Carrier.new(@proposal, by: @user).carry_out!
          Turns.decided!(@proposal)
          DraftSent.announce!(@proposal) if @proposal.private?
        rescue NotAllowed
          @proposal.update!(state: KEPT, sent_text: nil, edited: false, decided_by: nil, decided_at: nil) if @proposal.refused?
          raise
        end
      end
    end
  end
end
