# frozen_string_literal: true

# TikTok Shop's webhook (capability tiktok-shop-channel): TikTok's
# notifications about connected shops, a buyer's message among them. Outside
# any account and session: only the signature TikTok makes over the raw body
# with the app's secret opens it (Inclamo::TiktokShop::Signature.webhook_valid?),
# checked before the body is parsed. A notification without it is refused
# with 401 and nothing is written or queued. A signed one is answered 200 at
# once and processed off the request by Inclamo::TiktokShop::InboundJob, which
# also takes each message once however often TikTok delivers it.
#
# An installation without the TikTok Shop app answers 404.
class Inclamo::TiktokShop::WebhooksController < ActionController::API
  # TikTok's notifications are a few hundred bytes.
  MAX_BODY_BYTES = 64.kilobytes

  def create
    return render json: { error: 'not_configured' }, status: :not_found unless Inclamo::TiktokShop.configured?
    return head :payload_too_large if request.content_length.to_i > MAX_BODY_BYTES

    body = request.raw_post.to_s
    return head :payload_too_large if body.bytesize > MAX_BODY_BYTES
    return head :unauthorized unless Inclamo::TiktokShop::Signature.webhook_valid?(raw_body: body, authorization: request.authorization)

    notification = parse(body)
    return head :bad_request unless notification

    Inclamo::TiktokShop::InboundJob.perform_later(notification)
    head :ok
  end

  private

  def parse(body)
    value = JSON.parse(body)
    value if value.is_a?(Hash)
  rescue JSON::ParserError
    nil
  end
end
