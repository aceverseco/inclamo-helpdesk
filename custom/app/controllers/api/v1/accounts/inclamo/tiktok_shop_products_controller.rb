# frozen_string_literal: true

# The shop's live products, searched by title or SKU from a conversation, to
# send one as a card (capability tiktok-shop-channel). Read from the shop's
# map of its TikTok listing (Inclamo::TiktokShop::Products), at most 10.
class Api::V1::Accounts::Inclamo::TiktokShopProductsController < Api::V1::Accounts::Inclamo::TiktokShopConversationController
  include Api::V1::Accounts::Inclamo::TiktokShopAnswers

  # GET .../tiktok_shop/conversations/:conversation_id/products?query=
  def index
    return unless tiktok_shop_reachable?

    rows = ::Inclamo::TiktokShop::Products.new(@tiktok_shop_connection).search(params[:query])
    render json: { products: rows.map { |row| ::Inclamo::TiktokShop::Products.present(row) } }
  end
end
