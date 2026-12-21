# frozen_string_literal: true

# The shop's live products, searched by title or SKU, for the AI agent
# (docs/ai-connector.md §5.5): only products live in the shop's TikTok
# listing, with TikTok's price and stock, at most 10.
class Api::V1::Accounts::Inclamo::AiTiktokShopProductsController < Api::V1::Accounts::Inclamo::AiTiktokShopController
  include Api::V1::Accounts::Inclamo::AiTiktokShopAnswers

  # GET .../ai/conversations/:conversation_id/tiktok/products?query=
  def index
    return unless tiktok_shop_reachable?

    rows = ::Inclamo::TiktokShop::Products.new(@tiktok_shop_connection).search(params[:query])
    render json: { products: rows.map { |row| ::Inclamo::TiktokShop::Products.present(row) } }
  end
end
