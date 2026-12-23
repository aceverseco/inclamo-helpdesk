# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # Does what was decided, through the services a person's own action uses,
      # so that "once", the platform's time limits and lost answers are held in
      # one place: PrivateMessage and Moderation here, ReplyService for a public
      # reply (Publication writes its message, and Chatwoot's send job publishes
      # it like any other). The one file that calls them for the agent.
      class Carrier
        # The state the action asks for is there already.
        DONE_BEFORE = %w[already_hidden already_liked].freeze

        # by: the person who sent the draft, or nil for the agent itself.
        def initialize(proposal, by: nil)
          @proposal = proposal
          @by = by
        end

        # Carries out a proposal that is `taken`. Raises NotAllowed when it was not
        # done; the proposal then says so.
        def carry_out!
          action = @proposal.private? ? send_privately : Moderation.new(comment: comment, user: @by).perform(@proposal.kind)
          @proposal.update!(state: 'done', comment_action: action, reason: nil)
        rescue NotAllowed => e
          return @proposal.update!(state: 'done', reason: nil) if DONE_BEFORE.include?(e.code)

          @proposal.update!(state: e.code == 'outcome_unknown' ? 'unknown' : 'refused', reason: e.code)
          raise
        end

        # The private message as it leaves, but for the product's link.
        def self.private_text(proposal, product)
          [proposal.introduction, proposal.sent_text || proposal.proposed_text, product&.line(proposal.language)].compact_blank.join("\n\n")
        end

        private

        def comment
          @proposal.comment
        end

        def send_privately
          product = Product.find(@proposal.account, @proposal.product_id, @proposal.variant_id) if @proposal.product_id
          PrivateMessage.new(comment: comment, user: @by).perform(text: self.class.private_text(@proposal, product), product_id: @proposal.product_id)
        end
      end
    end
  end
end
