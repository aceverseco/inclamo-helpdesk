# frozen_string_literal: true

# Every five minutes, brings the accounts of comments in step with the
# connected Pages and the switches (Inclamo::Comments::Connections).
class Inclamo::Comments::SyncConnectionsJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    Inclamo::Comments::Connections.sync_all
  end
end
