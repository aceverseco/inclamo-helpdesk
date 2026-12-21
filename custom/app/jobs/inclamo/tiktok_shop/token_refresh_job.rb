# frozen_string_literal: true

# Every hour, the access tokens of connected shops that run out soon are
# renewed with their refresh tokens.
# With a connection id, only that shop's (capability tiktok-shop-channel).
#
# Not built yet: does nothing. Does nothing either on an installation without
# the TikTok Shop app (Inclamo::TiktokShop.configured?).
class Inclamo::TiktokShop::TokenRefreshJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform(_connection_id = nil)
    nil unless Inclamo::TiktokShop.configured?
  end
end
