# frozen_string_literal: true

# Follows one notice of Meta's about a comment (Inclamo::Meta::CommentEvents).
# In the queue of CommentRefreshJob, behind the private messages: under a busy
# post hundreds come at once, and each asks Meta.
class Inclamo::Meta::CommentEventJob < ApplicationJob
  queue_as :low
  self.enqueue_after_transaction_commit = :always

  # The comment did not come in for one of the accounts.
  class Unanswered < StandardError; end

  # The last time after more than an hour; the refresh finds the comment too.
  retry_on Unanswered, wait: :polynomially_longer, attempts: 8 do |job, _error|
    Rails.logger.warn("Inclamo: no comment came in after notice #{job.arguments.first}; it is left to the refresh.")
  end

  def perform(event_id)
    event = Inclamo::MetaCommentEvent.find_by(id: event_id, done_at: nil)
    return unless event
    raise Unanswered unless Inclamo::Meta::CommentEvents.follow(event)

    event.update!(done_at: Time.current)
  end
end
