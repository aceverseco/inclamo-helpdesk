# frozen_string_literal: true

# An account can be deleted while rows of the overlay hold it back (a foreign
# key to the account without an action). Chatwoot destroys the account's
# conversations, contacts and inboxes in batches of their own and the account
# last, so it would lose them and then be refused, at every attempt. Those rows
# go first, by the list the erasure of a store keeps
# (Inclamo::Erasure::References). Every deletion of an account comes here: from
# the operator's console, by the platform API, and of an account marked for
# deletion; after the erasure of a store there is nothing left to remove.
#
# Prepended through Chatwoot's extension hook,
# `DeleteObjectJob.prepend_mod_with('DeleteObjectJob')` (app/jobs/delete_object_job.rb:43).
module Custom::DeleteObjectJob
  def perform(object, *)
    Inclamo::Erasure::References.delete_rows(object.id) if object.is_a?(::Account)
    super
  end
end
