# frozen_string_literal: true

# A product or order card the AI agent sends to the buyer, only while the
# conversation is Pending, under the protected reply's lock
# (docs/ai-connector.md §5.4, §5.5).
#
# Not built yet: answers 501 after the checks of AiTiktokShopController.
class Api::V1::Accounts::Inclamo::AiTiktokShopCardsController < Api::V1::Accounts::Inclamo::AiTiktokShopController
  # POST .../ai/conversations/:conversation_id/tiktok/cards
  def create
    not_implemented
  end
end
