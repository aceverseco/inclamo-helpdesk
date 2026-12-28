# frozen_string_literal: true

# Every ten minutes, the messages of connected shops' conversations that TikTok
# has and the helpdesk missed are received (capability tiktok-shop-channel),
# through the webhook's own path, so a message already taken is not taken
# again (Inclamo::TiktokShop::Inbound::Sync, which also says how far a run
# reads and keeps it within TikTok's daily quota). With a connection id, only
# that shop's. A shop TikTok does not answer for is left until the next run.
#
# Does nothing on an installation without the TikTok Shop app
# (Inclamo::TiktokShop.configured?).
class Inclamo::TiktokShop::ReconcileJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform(connection_id = nil)
    return unless Inclamo::TiktokShop.configured?

    connections = Inclamo::TiktokShopConnection.active.where.not(inbox_id: nil)
    connections = connections.where(id: connection_id) if connection_id
    connections.find_each { |connection| reconcile(connection) }
  end

  private

  def reconcile(connection)
    results = Inclamo::TiktokShop::Inbound::Sync.new(connection).recent
    return unless results[:created].positive?

    Rails.logger.info("[inclamo tiktok shop] reconcile took #{results[:created]} missed messages of shop #{connection.shop_id}")
  rescue Inclamo::TiktokShop::Error => e
    Rails.logger.warn("[inclamo tiktok shop] reconcile of shop #{connection.shop_id} stopped: #{e.class.name} #{e.code}".strip)
  end
end
