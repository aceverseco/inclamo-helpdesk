# frozen_string_literal: true

# Brings the subscription of one Page in order (Inclamo::Meta::PageSubscription).
# Takes Meta's id of the Page and never a token: a job's arguments are logged.
class Inclamo::Meta::SubscriptionJob < ApplicationJob
  queue_as :default
  # It is asked for in the middle of Chatwoot's own writes of a Page.
  self.enqueue_after_transaction_commit = :always

  # Meta did not answer about a Page without a setup: nothing records that, and
  # the hourly job, which goes by the setups, never comes to the Page.
  class Unanswered < StandardError; end

  # The last time after more than an hour.
  retry_on Unanswered, wait: :polynomially_longer, attempts: 8 do |job, _error|
    Rails.logger.warn("Inclamo: Meta did not answer about the subscription of Page #{job.arguments.first}; it is left as it is.")
  end

  def perform(page_id)
    raise Unanswered if Inclamo::Meta::PageSubscription.reconcile(page_id)
  end
end
