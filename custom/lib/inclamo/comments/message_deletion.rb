# frozen_string_literal: true

module Inclamo
  module Comments
    # Chatwoot's "Delete" of a message only blanks it in the helpdesk. In a
    # comments conversation a published reply is deleted on the platform first
    # (ReplyDeletion), and stays in the helpdesk with the reason when the
    # platform refuses. A commenter's message takes the text of its comment with
    # it. Every other conversation keeps Chatwoot's deletion as it is. Prepended to
    # Api::V1::Accounts::Conversations::MessagesController in
    # custom/config/overlay.rb.
    module MessageDeletion
      def destroy
        of_comments = Mapping.comments_inbox?(@conversation.inbox)
        ReplyDeletion.new(message: message, user: Current.user).perform if of_comments
        super
        Inclamo::Comment.received.where(message_id: message.id).find_each(&:message_deleted!) if of_comments
      rescue NotAllowed => e
        render json: Comments.refusal_body(e), status: e.http_status
      end
    end
  end
end
