# frozen_string_literal: true

# TikTok's webhook of comments (capability social-comments): one address for
# every TikTok account that authorized the installation's app. Outside any account
# and session: only TikTok's signature over the time and the raw body opens it,
# checked before the body is parsed (Inclamo::Comments::Tiktok::Signature); a
# delivery taken before is answered and left. TikTok asks for 200 at once, so the
# work is EventsJob's; an event of anything but a comment is answered and dropped.
#
# An installation without the app answers 404. With the platform off, events are
# counted and dropped.
class Inclamo::Comments::Tiktok::WebhooksController < ActionController::API
  # TikTok's events are a few hundred bytes.
  MAX_BODY_BYTES = 64.kilobytes

  def create
    return head :not_found unless Inclamo::Comments::Tiktok.configured?
    return head :payload_too_large if request.content_length.to_i > MAX_BODY_BYTES

    body = request.raw_post.to_s
    return head :payload_too_large if body.bytesize > MAX_BODY_BYTES
    return head :unauthorized unless signature.valid?(signed, body)

    event = parse(body)
    return head :bad_request unless event

    take(event) if signature.first_time?(signed)
    head :ok
  end

  private

  def take(event)
    entry = Inclamo::Comments::Receiving::Tiktok.entry_of(event)
    return unless entry
    return Inclamo::CommentAccount.count_dropped!(platform, entry['id'], entry['changes'].size) unless Inclamo::Comments.enabled?(platform)

    Inclamo::Comments::EventsJob.perform_later(platform, [entry])
  rescue StandardError
    signature.forget(signed)
    raise
  end

  def platform
    Inclamo::Comments::TIKTOK
  end

  def signature
    Inclamo::Comments::Tiktok::Signature
  end

  def signed
    request.headers[signature::HEADER]
  end

  def parse(body)
    value = JSON.parse(body)
    value if value.is_a?(Hash)
  rescue JSON::ParserError
    nil
  end
end
