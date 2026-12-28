# frozen_string_literal: true

# How the dashboard's TikTok Shop calls of a conversation answer what they
# could not do (capability tiktok-shop-channel): a shop that is no longer
# connected, or an installation without the TikTok Shop app, is a conflict;
# TikTok that did not answer, or refused to, is a bad gateway with the reason.
# Each answer names its error and the words for it.
module Api::V1::Accounts::Inclamo::TiktokShopAnswers
  private

  # Whether TikTok can be asked for this conversation's shop; answers why not otherwise.
  def tiktok_shop_reachable?
    if !::Inclamo::TiktokShop.configured?
      refuse_tiktok_shop(:not_configured, :conflict)
    elsif !@tiktok_shop_connection.connected?
      refuse_tiktok_shop(:not_connected, :conflict, status: @tiktok_shop_connection.status)
    else
      return true
    end
    false
  end

  # Renders what the block answers, or that TikTok did not answer.
  def answer_from_tiktok_shop
    yield
  rescue ::Inclamo::TiktokShop::Error::NotConfigured
    refuse_tiktok_shop(:not_connected, :conflict, status: @tiktok_shop_connection.status)
  rescue ::Inclamo::TiktokShop::Error => e
    refuse_tiktok_shop(:tiktok_unavailable, :bad_gateway, reason: e.class.name.demodulize.underscore)
  end

  def refuse_tiktok_shop(code, http_status, extra = {})
    render json: { error: code, message: I18n.t("inclamo.tiktok_shop.errors.#{code}") }.merge(extra), status: http_status
  end
end
