# frozen_string_literal: true

# Every hour, the access tokens of connected shops that run out within
# Inclamo::TiktokShop::TokenRenewal::MARGIN are renewed with their refresh
# tokens, and a shop whose authorization has run out or is refused stops
# (capability tiktok-shop-channel). With a connection id, only that shop's.
# Does nothing on an installation without the TikTok Shop app
# (Inclamo::TiktokShop.configured?). One shop's failure does not stop the
# others.
class Inclamo::TiktokShop::TokenRefreshJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform(connection_id = nil)
    return unless Inclamo::TiktokShop.configured?

    scope = Inclamo::TiktokShop::TokenRenewal.due
    scope = scope.where(id: connection_id) if connection_id
    scope.find_each do |connection|
      Inclamo::TiktokShop::TokenRenewal.call(connection)
    rescue StandardError => e
      Rails.logger.error("[inclamo] the TikTok Shop token of connection #{connection.id} could not be renewed: #{e.class}")
      ChatwootExceptionTracker.new(e, account: connection.account).capture_exception
    end
  end
end
