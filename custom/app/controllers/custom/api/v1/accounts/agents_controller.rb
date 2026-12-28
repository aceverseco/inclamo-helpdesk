# frozen_string_literal: true

# Removing a person from an account. Chatwoot deletes the user of one who was
# left without accounts by a job that does not look again; ours does. Prepended
# through the extension hook at the end of Chatwoot's controller.
module Custom::Api::V1::Accounts::AgentsController
  private

  def delete_user_record(agent)
    Inclamo::RemovedAgentJob.perform_later(agent) if agent.reload.account_users.blank?
  end
end
