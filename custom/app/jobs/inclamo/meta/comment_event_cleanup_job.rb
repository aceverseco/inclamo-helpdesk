# frozen_string_literal: true

# Removes Meta's notices of comments a week after they came: Meta repeats one
# for a day and a half at most. Scheduled by the overlay once a day.
class Inclamo::Meta::CommentEventCleanupJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    Inclamo::MetaCommentEvent.where(created_at: ...Inclamo::MetaCommentEvent::KEPT_FOR.ago).in_batches(of: 1000).delete_all
  end
end
