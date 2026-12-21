# frozen_string_literal: true

# One TikTok Shop webhook notification, processed off the request once the
# webhook has checked its signature (capability tiktok-shop-channel): a
# buyer's message, or a shop's cancelled authorization. The argument is the
# parsed body as TikTok sent it (string keys).
#
# Not built yet: does nothing. Does nothing either on an installation without
# the TikTok Shop app (Inclamo::TiktokShop.configured?).
class Inclamo::TiktokShop::InboundJob < ApplicationJob
  queue_as :default

  def perform(_notification)
    nil unless Inclamo::TiktokShop.configured?
  end
end
