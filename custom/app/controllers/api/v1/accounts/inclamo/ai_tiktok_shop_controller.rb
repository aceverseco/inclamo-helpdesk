# frozen_string_literal: true

# What the AI agent's TikTok Shop calls share (docs/ai-connector.md §5.5):
# the checks of Api::V1::Accounts::Inclamo::AiConversationsController (the
# connected AI agent's bot token, 401; a conversation of the connected
# inboxes, 403), then a conversation that is not a TikTok Shop conversation is
# refused with 409 `not_tiktok_shop`. Decided by the conversation's inbox,
# not by its editable `inclamo_channel` attribute.
class Api::V1::Accounts::Inclamo::AiTiktokShopController < Api::V1::Accounts::Inclamo::AiConversationsController
  before_action :require_tiktok_shop_conversation

  private

  def require_tiktok_shop_conversation
    @tiktok_shop_connection = ::Inclamo::TiktokShop::Mapping.connection_for(@conversation.inbox)
    return if @tiktok_shop_connection

    refuse(:not_tiktok_shop, :conflict)
  end

  def not_implemented
    render json: { error: 'not_implemented' }, status: :not_implemented
  end
end
