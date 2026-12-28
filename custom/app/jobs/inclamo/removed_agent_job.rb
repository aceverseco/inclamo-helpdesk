# frozen_string_literal: true

# Deletes the user of a person who was removed from their last account, as
# Chatwoot's own job does, unless an account has taken them in by the time it
# runs. It waits in the queue behind everything else, and meanwhile the store
# app may have made them the administrator of a store's account
# (Inclamo::Provisioning::Provision, which holds the same lock).
class Inclamo::RemovedAgentJob < DeleteObjectJob
  def perform(user)
    user.with_lock { super if user.account_users.blank? }
  end
end
