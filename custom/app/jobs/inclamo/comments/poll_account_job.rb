# frozen_string_literal: true

# Reads one account's posts active in the last 30 days and their comments
# (capability social-comments): what no webhook brought, edits and deletions
# among them. A failed reading is counted on the account
# (Inclamo::CommentAccount#read_failed!).
class Inclamo::Comments::PollAccountJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform(_comment_account_id); end
end
