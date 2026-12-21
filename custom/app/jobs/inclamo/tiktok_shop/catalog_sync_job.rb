# frozen_string_literal: true

# Once a day, the live products of connected shops are read into
# Inclamo::TiktokShopProduct (Inclamo::TiktokShop::Products#sync!), one job
# per shop. With a connection id, only that shop's (capability
# tiktok-shop-channel). Does nothing on an installation without the TikTok
# Shop app (Inclamo::TiktokShop.configured?).
class Inclamo::TiktokShop::CatalogSyncJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform(connection_id = nil)
    return unless Inclamo::TiktokShop.configured?

    if connection_id.nil?
      Inclamo::TiktokShopConnection.active.pluck(:id).each { |id| self.class.perform_later(id) }
      return
    end

    connection = Inclamo::TiktokShopConnection.active.find_by(id: connection_id)
    return unless connection

    Inclamo::TiktokShop::Products.new(connection).sync!
    nil
  rescue Inclamo::TiktokShop::Error => e
    # The next run reads the listing again; the map keeps what it knew.
    Rails.logger.warn("[inclamo] TikTok Shop catalog of connection #{connection_id} not synced: #{e.class.name} #{e.code}")
    nil
  end
end
