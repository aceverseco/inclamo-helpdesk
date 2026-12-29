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
# conversation an administrator asks for. A contact's does not, and removes them
# by itself (Custom::Concerns::Contact).
#
# Prepended through Chatwoot's extension hook,
# `DeleteObjectJob.prepend_mod_with('DeleteObjectJob')` (app/jobs/delete_object_job.rb:43).
module Custom::DeleteObjectJob
  def perform(object, *)
    Inclamo::Erasure::References.delete_rows_holding(object)
    super
  end
end
