# frozen_string_literal: true

# Every five minutes, starts the readings that are due (capability
# social-comments): one PollAccountJob for each account whose comments are
# received and whose last reading is older than its platform's step
# (Inclamo::Comments::Platform#poll_every). A failed reading leaves the time of
# the last good one, so it is tried again with the next run. Does nothing for a
# platform that is off.
class Inclamo::Comments::PollJob < ApplicationJob
  queue_as :scheduled_jobs

  # A reading is due this much early, or the seconds between two runs would put
  # it off to the next one.
  SLACK = 1.minute

  def perform
    Inclamo::Comments.platforms.each do |platform|
      due = Inclamo::Comments::Platform.for(platform).poll_every.ago + SLACK
      accounts = Inclamo::CommentAccount.receiving(platform)
      accounts.where(comments_read_at: nil).or(accounts.where(comments_read_at: ..due)).find_each do |comment_account|
        Inclamo::Comments::PollAccountJob.perform_later(comment_account.id)
      end
    end
  end
end
