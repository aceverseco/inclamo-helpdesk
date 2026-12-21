# frozen_string_literal: true

# The TikTok Shop section of a conversation (capability tiktok-shop-channel):
# the buyer's orders of this shop, and one order with its tracking.
#
# Not built yet: answers 501.
class Api::V1::Accounts::Inclamo::TiktokShopPanelsController < Api::V1::Accounts::Inclamo::TiktokShopConversationController
  # GET .../tiktok_shop/conversations/:conversation_id/panel
  def show
    not_implemented
  end

  # GET .../tiktok_shop/conversations/:conversation_id/orders/:order_id
  def order
    not_implemented
  end
end
