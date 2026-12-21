# frozen_string_literal: true

# TikTok Shop's webhook (capability tiktok-shop-channel): TikTok's
# notifications about connected shops, a buyer's message among them. Outside
# any account and session: only the signature TikTok makes over the raw body
# with the app's secret opens it (Inclamo::TiktokShop::Signature.webhook_valid?);
# the notification is then processed off the request by
# Inclamo::TiktokShop::InboundJob.
#
# Not built yet: answers 501.
class Inclamo::TiktokShop::WebhooksController < ActionController::API
  def create
    render json: { error: 'not_implemented' }, status: :not_implemented
  end
end
