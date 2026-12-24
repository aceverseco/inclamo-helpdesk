# frozen_string_literal: true

module Inclamo
  module Comments
    # Deletes a published public reply on the platform before Chatwoot blanks
    # its message (MessageDeletion). Raises NotAllowed when the platform refuses
    # or does not answer: the message then stays. Returns when there is nothing
    # to delete on the platform.
    #
    # The store's reply may have been written here or in the platform's own app.
    # A commenter's message is only blanked in the helpdesk, as in any inbox:
    # the comment itself is deleted from the post's card.
    class ReplyDeletion
      include PlatformCall

      def initialize(message:, user:)
        @message = message
        @user = user
      end

      def perform
        return if @message.private? || !(@message.outgoing? || @message.template?)

        own = published_comment
        return if own.nil? || own.deleted_on_platform?

        Moderation.new(comment: own, user: @user).perform('delete')
      end

      private

      # The reply as a comment of the store's own, or nil when the platform has none.
      def published_comment
        action = withhold
        return Mapping.comment_for(@message) unless action
        return if action.refused?
        return PublishedReply.record!(action) if action.done?

        # A run is at work on it, or left it without an outcome.
        raise NotAllowed, :reply_in_progress if action.pending? && action.updated_at > Inclamo::CommentAction::AT_WORK_FOR.ago

        PublishedReply.record!(action) if left_under_the_post?(action)
      end

      # The message's action, or nil. A message nobody tried to publish yet is
      # marked as deleted under its lock, so that the send job, which looks
      # under the same lock, leaves it.
      def withhold
        @message.with_lock do
          action = Inclamo::CommentAction.public_reply_of(@message)
          @message.update!(content_attributes: @message.content_attributes.to_h.merge('deleted' => true)) if action.nil? && @message.source_id.blank?
          action
        end
      end

      def left_under_the_post?(action)
        return true if PublishedReply.found?(action, client_of(action.comment.comment_account))
        raise NotAllowed, :reply_in_progress if action.open_yet?

        action.failed!(Error::Refused.new(code: 'not_published'))
        false
      rescue Error => e
        raise not_done(action, e)
      end
    end
  end
end
