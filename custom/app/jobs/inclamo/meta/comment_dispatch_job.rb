# frozen_string_literal: true

# Sends the next of the replies that the AI may send by itself in one account
# (Inclamo::Meta::CommentDispatch), and comes back for the one after it. In the
# queue of comments: what has to wait never holds up a private message.
class Inclamo::Meta::CommentDispatchJob < ApplicationJob
  queue_as :low
  self.enqueue_after_transaction_commit = :always

  # Later ones are found by CommentTurnsJob, every minute.
  SOON = 1.minute

  def perform(account_id)
    return self.class.perform_later(account_id) if Inclamo::Meta::CommentDispatch.call(account_id)

    time = Inclamo::Meta::CommentDispatch.next_at(account_id)
    return if time.nil? || time > SOON.from_now

    # One is enough, however many have been told to wait for the same moment.
    first = ::Redis::Alfred.set("inclamo:meta:comment-dispatch:#{account_id}:#{time.to_i}", '1', nx: true, ex: 2 * SOON.to_i)
    self.class.set(wait_until: time).perform_later(account_id) if first
  end
end
