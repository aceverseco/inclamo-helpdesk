# frozen_string_literal: true

# Every two minutes, the comments of every source set up for them, each in a job
# of its own. Without any it is one query.
class Inclamo::Meta::CommentRefreshAllJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    Inclamo::MetaCommentSource.find_each.select(&:wanted?).each { |setup| Inclamo::Meta::CommentRefreshJob.perform_later(setup.id) }
  end
end
