# frozen_string_literal: true

# An account, an inbox or a conversation can be deleted while rows of the
# overlay hold it back (a foreign key without an action). Chatwoot destroys the
# conversations, contacts and inboxes of an account, or the conversations and
# contact inboxes of an inbox, one by one and the thing itself last, so it would
# lose part of them and then be refused, at every attempt. Those rows go first,
# by the list the erasure of a store keeps (Inclamo::Erasure::References).
#
# Every deletion of an account comes here: from the operator's console, by the
# platform API, and of an account marked for deletion; after the erasure of a
# store there is nothing left to remove. So does the one of an inbox or a
# conversation an administrator asks for.
#
# Prepended through Chatwoot's extension hook,
# `DeleteObjectJob.prepend_mod_with('DeleteObjectJob')` (app/jobs/delete_object_job.rb:43).
module Custom::DeleteObjectJob
  def perform(object, *)
    remove_what_holds_back(object)
    super
  end

  private

  def remove_what_holds_back(object)
    references = Inclamo::Erasure::References
    case object
    when ::Account
      references.delete_rows(object.id)
    when ::Inbox
      references.delete_rows_of('conversation_id', object.conversations)
      references.delete_rows_of('contact_inbox_id', object.contact_inboxes)
    when ::Conversation
      references.delete_rows_of('conversation_id', ::Conversation.where(id: object.id))
    end
  end
end
