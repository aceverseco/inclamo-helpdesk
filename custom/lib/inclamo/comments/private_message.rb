# frozen_string_literal: true

module Inclamo
  module Comments
    # Sends the one private message a platform takes to a comment, with a product
    # or without, and writes it into the Page's Messenger or Instagram inbox
    # (capability social-comments). Raises NotAllowed when it was not sent.
    #
    # "One" and the platform's time limit are checked under the comment's lock
    # before the call, together with the action's row, so of two people at once
    # only one reaches the platform. A call without an answer keeps the comment's
    # message as unknown: it may have been delivered, so no other is sent.
    #
    # The product comes from ProductOffer, which reads the store and builds the
    # link; the link carries the action's id.
    class PrivateMessage
      include PlatformCall

      def initialize(comment:, user:)
        @comment = comment
        @user = user
        @rules = comment.platform_rules
      end

      # Answers the finished action.
      def perform(text:, product_id: nil)
        text = text.to_s.strip
        client = client_of(@comment.comment_account)
        # Said before the store is asked for the product; checked again under the lock.
        refuse_if(@rules.refusal(:private_message, @comment))
        offer = ProductOffer.find(@comment.account, product_id) if product_id.present?
        refuse_if(offer ? offer.text_refusal(text, @rules) : @rules.private_text_refusal(text))

        action = begin_action(text, offer)
        sent = send_out(client, action)
        DirectMessage.new(action: action, message_id: sent.message_id, recipient_id: sent.recipient_id).write!
        action
      end

      private

      def begin_action(text, offer)
        @comment.with_lock do
          refuse_if(@rules.refusal(:private_message, @comment))
          action = Inclamo::CommentAction.begin!(comment: @comment, kind: Inclamo::CommentAction::PRIVATE_MESSAGE, user: @user, content: text,
                                                 product_id: offer&.product_id)
          action.update!(content: offer.message(text, action)) if offer
          action
        end
      end

      def send_out(client, action)
        sent = client.private_message(@comment.external_id, text: action.content)
        action.done!(external_id: sent.message_id)
        sent
      rescue Error => e
        raise not_done(action, e)
      end
    end
  end
end
