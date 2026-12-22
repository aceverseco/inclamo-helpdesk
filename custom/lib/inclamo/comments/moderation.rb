# frozen_string_literal: true

module Inclamo
  module Comments
    # What a team member does with a comment beside answering it: hides it and
    # shows it again, likes it and takes the like back, deletes it (capability
    # social-comments). The platform's rules are asked first (Platform#refusal);
    # the action's row says who did it, before the platform is called, and how
    # it ended (Inclamo::CommentAction). Raises NotAllowed when it was not done.
    #
    # A call without an answer may be made again: each of them leaves the
    # comment in the same state the second time.
    class Moderation
      include PlatformCall

      KINDS = %w[hide show like unlike delete].freeze

      def initialize(comment:, user:)
        @comment = comment
        @user = user
      end

      def perform(kind)
        raise ArgumentError, "unknown action #{kind.inspect}" unless KINDS.include?(kind)

        client = client_of(@comment.comment_account)
        action = begin_action(kind)
        carry_out(client, action)
        show_deletion if kind == 'delete'
        action
      end

      private

      def begin_action(kind)
        @comment.with_lock do
          refuse_if(@comment.platform_rules.refusal(kind, @comment))
          Inclamo::CommentAction.begin!(comment: @comment, kind: kind, user: @user)
        end
      end

      def carry_out(client, action)
        client.public_send(action.kind, @comment.external_id)
        action.done!
      rescue Error => e
        raise not_done(action, e)
      end

      # A commenter's comment keeps its text, with a mark. The store's own reply
      # answers nothing any more, and its message looks as Chatwoot's own Delete
      # leaves one (MessagesController#destroy).
      def show_deletion
        return Receiving::Display.refresh!(@comment) unless @comment.own?

        @comment.no_longer_answers!
        message = @comment.message
        return unless message

        message.update!(content: I18n.t('conversations.messages.deleted'), content_type: :text, content_attributes: { deleted: true })
        message.attachments.destroy_all
      end
    end
  end
end
