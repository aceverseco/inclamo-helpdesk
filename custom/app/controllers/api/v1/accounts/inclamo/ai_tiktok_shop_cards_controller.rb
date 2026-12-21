# frozen_string_literal: true

# A product or order card the AI agent sends to the buyer (docs/ai-connector.md
# §5.4, §5.5): checked against TikTok first (Inclamo::TiktokShop::Cards),
# outside any lock, then posted as the agent's message only while the
# conversation is Pending, under the protected reply's lock.
class Api::V1::Accounts::Inclamo::AiTiktokShopCardsController < Api::V1::Accounts::Inclamo::AiTiktokShopController
  include Api::V1::Accounts::Inclamo::AiTiktokShopAnswers

  # POST .../ai/conversations/:conversation_id/tiktok/cards
  # {"type": "product", "product_id": "..."} or {"type": "order", "order_id": "..."}
  def create
    return unless tiktok_shop_reachable?
    # Read again under the lock below; asked here so that TikTok is not.
    return refuse(:conversation_not_pending, :conflict, status: @conversation.status) unless @conversation.pending?

    answer_from_tiktok_shop do
      card = ::Inclamo::TiktokShop::Cards.new(connection: @tiktok_shop_connection, conversation: @conversation)
                                         .prepare(params.permit(:type, :product_id, :order_id).to_h)
      post_card(card)
    rescue ::Inclamo::TiktokShop::Cards::Refused => e
      refuse(e.code, e.http_status)
    end
  end

  private

  def post_card(card)
    reply = ::Inclamo::Ai::ProtectedReply.new(conversation: @conversation, bot: @resource, content: card[:content],
                                              content_attributes: card[:content_attributes])
    message = reply.perform
    return refuse(:conversation_not_pending, :conflict, status: reply.status) unless message

    render json: { id: message.id }, status: :created
  end
end
