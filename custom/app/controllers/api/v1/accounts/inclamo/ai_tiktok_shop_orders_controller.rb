# frozen_string_literal: true

# The buyer's TikTok Shop orders, for the AI agent (docs/ai-connector.md §5.5):
# only the conversation's buyer's, newest first.
#
# Not built yet: answers 501 after the checks of AiTiktokShopController.
class Api::V1::Accounts::Inclamo::AiTiktokShopOrdersController < Api::V1::Accounts::Inclamo::AiTiktokShopController
  # GET .../ai/conversations/:conversation_id/tiktok/orders
  def index
    not_implemented
  end

  # GET .../ai/conversations/:conversation_id/tiktok/orders/:order_id
  def show
    not_implemented
  end
end
