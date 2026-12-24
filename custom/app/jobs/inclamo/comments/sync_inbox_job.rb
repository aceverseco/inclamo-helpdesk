# frozen_string_literal: true

# The comments of a Page or of its Instagram account were just set up: they
# are received (Inclamo::Comments::Connections) without waiting for the next
# run of SyncConnectionsJob.
class Inclamo::Comments::SyncInboxJob < ApplicationJob
  queue_as :default

  def perform(inbox_id)
    inbox = Inbox.find_by(id: inbox_id)
    Inclamo::Comments::Connections.sync_inbox(inbox) if inbox
  end
end
