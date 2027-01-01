# frozen_string_literal: true

# Reads one shop (Inclamo::Marketplaces::Poll): the lists `feed_ids`, due at
# `due_at`, and the dialogs that wait. On the queue Chatwoot reads mailboxes on,
# so that no reading goes ahead of a reply. A job that is lost needs no repeat:
# the lists are due again before long.
class Inclamo::Marketplaces::PollJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform(connection_id, feed_ids, due_at)
    Inclamo::Marketplaces::Poll.call(connection_id, feed_ids, due_at)
  end
end
