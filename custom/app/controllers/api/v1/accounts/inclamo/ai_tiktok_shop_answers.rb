# frozen_string_literal: true

# How the AI agent's TikTok Shop calls answer what they could not do
# (docs/ai-connector.md §5.5): a shop that is no longer connected, or an
# installation without the TikTok Shop app, is `409 not_connected`; TikTok
# that did not answer, or refused to (a permission the app was not given, for
# one), is `502 tiktok_unavailable` with the reason. Used by
# the controllers under Api::V1::Accounts::Inclamo::AiTiktokShopController,
# whose `refuse` writes the answer.
module Api::V1::Accounts::Inclamo::AiTiktokShopAnswers
  private

  # Whether TikTok can be asked for this conversation's shop; answers why not otherwise.
  def tiktok_shop_reachable?
    return true if ::Inclamo::TiktokShop.configured? && @tiktok_shop_connection.connected?

    refuse(:not_connected, :conflict)
    false
  end

  # Renders what the block answers, or that TikTok did not answer.
  def answer_from_tiktok_shop
    yield
  rescue ::Inclamo::TiktokShop::Error::NotConfigured
    refuse(:not_connected, :conflict)
  rescue ::Inclamo::TiktokShop::Error => e
    refuse(:tiktok_unavailable, :bad_gateway, reason: e.class.name.demodulize.underscore)
  end
end
