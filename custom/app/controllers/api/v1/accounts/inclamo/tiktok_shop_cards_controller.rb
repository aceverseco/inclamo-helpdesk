# frozen_string_literal: true

# A product or order card a member sends to the buyer (capability
# tiktok-shop-channel): checked against TikTok (Inclamo::TiktokShop::Cards),
# then posted as the member's outgoing message, which the send job leaves to
# the buyer as TikTok's card. Like any reply of a person, it takes the
# conversation over from the AI agent.
class Api::V1::Accounts::Inclamo::TiktokShopCardsController < Api::V1::Accounts::Inclamo::TiktokShopConversationController
  include Api::V1::Accounts::Inclamo::TiktokShopAnswers

  # POST .../tiktok_shop/conversations/:conversation_id/cards
  # {"type": "product", "product_id": "..."} or {"type": "order", "order_id": "..."}
  def create
    return unless tiktok_shop_reachable?

    answer_from_tiktok_shop do
      card = ::Inclamo::TiktokShop::Cards.new(connection: @tiktok_shop_connection, conversation: @conversation)
                                         .prepare(params.permit(:type, :product_id, :order_id).to_h)
      message = Messages::MessageBuilder.new(Current.user, @conversation, card.merge(message_type: 'outgoing').with_indifferent_access).perform
      render json: { id: message.id }, status: :created
    rescue ::Inclamo::TiktokShop::Cards::Refused => e
      refuse_tiktok_shop(e.code, e.http_status)
    end
  end
end
