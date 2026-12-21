# frozen_string_literal: true

# The shop's live products, searched by title or SKU from a conversation, to
# send one as a card (capability tiktok-shop-channel).
#
# Not built yet: answers 501.
class Api::V1::Accounts::Inclamo::TiktokShopProductsController < Api::V1::Accounts::Inclamo::TiktokShopConversationController
  # GET .../tiktok_shop/conversations/:conversation_id/products?query=
  def index
    not_implemented
  end
end
