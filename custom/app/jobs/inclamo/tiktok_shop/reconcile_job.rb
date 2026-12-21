# frozen_string_literal: true

# Every ten minutes, the messages of connected shops' conversations that TikTok
# has and the helpdesk missed are received.
# With a connection id, only that shop's (capability tiktok-shop-channel).
#
# Not built yet: does nothing. Does nothing either on an installation without
# the TikTok Shop app (Inclamo::TiktokShop.configured?).
class Inclamo::TiktokShop::ReconcileJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform(_connection_id = nil)
    nil unless Inclamo::TiktokShop.configured?
  end
end
