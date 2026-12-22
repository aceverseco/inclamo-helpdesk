# frozen_string_literal: true

# Reads one account's posts active in the last 30 days and their comments
# (capability social-comments, Inclamo::Comments::Receiving::Poll): what no
# webhook brought, edits and deletions among them. A failed reading is counted
# on the account (Inclamo::CommentAccount#read_failed!). One reading of an
# account at a time: a long one is not started again beside itself.
class Inclamo::Comments::PollAccountJob < ApplicationJob
  queue_as :scheduled_jobs

  # A reading that was killed holds the next one up for no longer than this.
  LOCKED_FOR = 10.minutes

  def perform(comment_account_id)
    comment_account = Inclamo::CommentAccount.find_by(id: comment_account_id)
    return unless comment_account&.receiving?

    alone(comment_account) { read(comment_account) }
  end

  private

  # What is not the platform's error is ours, and must be seen in the section too.
  def read(comment_account)
    Inclamo::Comments::Receiving::Poll.new(comment_account).call
  rescue StandardError => e
    Inclamo::Comments::Receiving.log(:error, "#{comment_account.platform} account #{comment_account.external_id} was not read: #{e.class.name}")
    comment_account.reload.read_failed!('not_saved')
  end

  def alone(comment_account)
    key = "inclamo:comments:poll:#{comment_account.id}"
    owner = SecureRandom.hex(8)
    return unless Redis::Alfred.set(key, owner, nx: true, ex: LOCKED_FOR)

    begin
      yield
    ensure
      Redis::Alfred.delete_if_equals(key, owner)
    end
  end
end
