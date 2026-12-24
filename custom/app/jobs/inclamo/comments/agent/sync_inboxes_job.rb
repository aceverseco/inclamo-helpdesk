# frozen_string_literal: true

# Brings the agent's comments inboxes in step with the store's switch
# (Inclamo::Comments::Agent::Inboxes): a comments inbox made while the switch is
# on, and an AI service that did not answer when it was turned off.
class Inclamo::Comments::Agent::SyncInboxesJob < ApplicationJob
  AGAIN_IN = 5.minutes

  queue_as :default
  retry_on Inclamo::Ai::Error, wait: AGAIN_IN, attempts: 12
  discard_on Inclamo::Ai::Error::NotConnected

  def perform(account_id)
    account = Account.find_by(id: account_id)
    Inclamo::Comments::Agent::Inboxes.call(account: account) if account
  end
end
