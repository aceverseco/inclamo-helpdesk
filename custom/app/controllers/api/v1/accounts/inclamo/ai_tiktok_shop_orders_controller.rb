# frozen_string_literal: true

# The buyer's TikTok Shop orders, for the AI agent (docs/ai-connector.md §5.5):
# only the conversation's buyer's, newest first, at most 10. Another buyer's
# order is answered as an order that does not exist.
class Api::V1::Accounts::Inclamo::AiTiktokShopOrdersController < Api::V1::Accounts::Inclamo::AiTiktokShopController
  include Api::V1::Accounts::Inclamo::AiTiktokShopAnswers

  # GET .../ai/conversations/:conversation_id/tiktok/orders
  def index
    return unless tiktok_shop_reachable?

    answer_from_tiktok_shop { render json: { orders: orders.list } }
  end

  # GET .../ai/conversations/:conversation_id/tiktok/orders/:order_id
  def show
    return unless tiktok_shop_reachable?

    answer_from_tiktok_shop do
      order = orders.find(params[:order_id].to_s)
      next refuse(:order_not_found, :not_found) unless order

      render json: { order: order }
    end
  end

  private

  def orders
    ::Inclamo::TiktokShop::Orders.new(connection: @tiktok_shop_connection, conversation: @conversation)
  end
end
