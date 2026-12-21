# frozen_string_literal: true

# The shop's live products, searched by title or SKU, for the AI agent
# (docs/ai-connector.md §5.5).
#
# Not built yet: answers 501 after the checks of AiTiktokShopController.
class Api::V1::Accounts::Inclamo::AiTiktokShopProductsController < Api::V1::Accounts::Inclamo::AiTiktokShopController
  # GET .../ai/conversations/:conversation_id/tiktok/products?query=
  def index
    not_implemented
  end
end
