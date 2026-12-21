# frozen_string_literal: true

# What the dashboard's TikTok Shop calls of one conversation share
# (capability tiktok-shop-channel): Chatwoot loads the conversation by its
# display id for a member who may see it, and a conversation that is not a
# TikTok Shop conversation is refused with 409 `not_tiktok_shop`.
class Api::V1::Accounts::Inclamo::TiktokShopConversationController < Api::V1::Accounts::Conversations::BaseController
  before_action :require_tiktok_shop_conversation

  private

  def require_tiktok_shop_conversation
    @tiktok_shop_connection = ::Inclamo::TiktokShop::Mapping.connection_for(@conversation.inbox)
    return if @tiktok_shop_connection

    render json: { error: 'not_tiktok_shop', message: I18n.t('inclamo.tiktok_shop.errors.not_tiktok_shop') }, status: :conflict
  end

  def not_implemented
    render json: { error: 'not_implemented' }, status: :not_implemented
  end
end
