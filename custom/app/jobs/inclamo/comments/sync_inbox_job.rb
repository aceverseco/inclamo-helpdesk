# frozen_string_literal: true

# A Page has just been connected: its accounts of comments are made and
# subscribed (Inclamo::Comments::Connections) without waiting for the next run
# of SyncConnectionsJob.
class Inclamo::Comments::SyncInboxJob < ApplicationJob
  queue_as :default

  def perform(inbox_id)
    inbox = Inbox.find_by(id: inbox_id)
    Inclamo::Comments::Connections.sync_inbox(inbox) if inbox
  end
end
