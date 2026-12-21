# frozen_string_literal: true

# A product or order card a member sends to the buyer (capability
# tiktok-shop-channel).
#
# Not built yet: answers 501.
class Api::V1::Accounts::Inclamo::TiktokShopCardsController < Api::V1::Accounts::Inclamo::TiktokShopConversationController
  # POST .../tiktok_shop/conversations/:conversation_id/cards
  def create
    not_implemented
  end
end
