# frozen_string_literal: true

# Reads one account's posts active in the last 30 days and their comments
# (capability social-comments, Inclamo::Comments::Receiving::Poll): what no
# webhook brought, edits and deletions among them. A failed reading is counted
# on the account (Inclamo::CommentAccount#read_failed!). One reading of an
# account at a time: a long one is not started again beside itself.
#
# A reading of TikTok's stops where its limits do not let it go on now
# (Receiving::TiktokPoll::Pause). The job ends then, keeps the lock and what is
# left of the reading, and starts itself again when there is something to do.
class Inclamo::Comments::PollAccountJob < ApplicationJob
  queue_as :scheduled_jobs

  # A reading that was killed holds the next one up for no longer than this.
  LOCKED_FOR = 10.minutes
  # Readings that wait for the same limit do not all go on in the same second.
  SPREAD = 5

  # `owner` names the reading that goes on, as it holds the lock.
  def perform(comment_account_id, owner = nil)
    comment_account = Inclamo::CommentAccount.find_by(id: comment_account_id)
    return unless comment_account

    alone(comment_account, owner) { |rest| read(comment_account, rest) if comment_account.receiving? }
  end

  private

  # What is not the platform's error is ours, and must be seen in the section too.
  def read(comment_account, rest)
    poll_of(comment_account, rest).call
  rescue StandardError => e
    Inclamo::Comments::Receiving.log(:error, "#{comment_account.platform} account #{comment_account.external_id} was not read: #{e.class.name}")
    comment_account.reload.read_failed!('not_saved')
  end

  def poll_of(comment_account, rest)
    receiving = Inclamo::Comments::Receiving
    comment_account.platform == Inclamo::Comments::TIKTOK ? receiving::TiktokPoll.new(comment_account, rest: rest) : receiving::Poll.new(comment_account)
  end

  # Yields what is left of the reading `owner` began, if it began one.
  def alone(comment_account, owner)
    key = "inclamo:comments:poll:#{comment_account.id}"
    if owner
      return unless Redis::Alfred.get(key) == owner

      rest = Redis::Alfred.get("#{key}:#{owner}")&.then { |kept| JSON.parse(kept) }
    else
      owner = SecureRandom.hex(8)
      return unless Redis::Alfred.set(key, owner, nx: true, ex: LOCKED_FOR)
    end

    begin
      result = yield(rest)
      paused = go_on_later(comment_account, key, owner, result) if result.is_a?(Inclamo::Comments::Receiving::TiktokPoll::Pause)
    ensure
      Redis::Alfred.delete_if_equals(key, owner) unless paused
    end
  end

  def go_on_later(comment_account, key, owner, pause)
    Redis::Alfred.set("#{key}:#{owner}", pause.rest.to_json, ex: LOCKED_FOR)
    self.class.set(wait: (pause.wait + rand(0..SPREAD)).seconds).perform_later(comment_account.id, owner)
  end
end
