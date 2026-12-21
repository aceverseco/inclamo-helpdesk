# frozen_string_literal: true

# The TikTok Shop section of a conversation (capability tiktok-shop-channel):
# the buyer's orders of this shop, and one order with its tracking, read from
# TikTok Shop. Read only: orders are handled in TikTok Shop, and no store
# order or customer is read for the conversation (Inclamo::TiktokShop::Panel).
class Api::V1::Accounts::Inclamo::TiktokShopPanelsController < Api::V1::Accounts::Inclamo::TiktokShopConversationController
  include Api::V1::Accounts::Inclamo::TiktokShopAnswers

  # GET .../tiktok_shop/conversations/:conversation_id/panel
  def show
    render json: ::Inclamo::TiktokShop::Panel.new(connection: @tiktok_shop_connection, conversation: @conversation).as_json
  end

  # GET .../tiktok_shop/conversations/:conversation_id/orders/:order_id
  # Another buyer's order is answered as an order that does not exist.
  def order
    return unless tiktok_shop_reachable?

    answer_from_tiktok_shop do
      order = ::Inclamo::TiktokShop::Orders.new(connection: @tiktok_shop_connection, conversation: @conversation).find(params[:order_id].to_s)
      next refuse_tiktok_shop(:order_not_found, :not_found) unless order

      render json: { order: order }
    end
  end
end
