# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # The signature of TikTok's webhooks ("Webhook verification"): the header
      # `Tiktok-Signature: t=<seconds>,s=<hex>`, where `s` is HMAC-SHA256, with the
      # app's secret as the key, of the time, a dot and the body as it came.
      # Checked before the body is parsed.
      #
      # TikTok signs each delivery with its own time, a repeated one too, so a
      # delivery signed more than TOLERANCE ago is refused; within it, a signature
      # is taken once (.first_time?).
      module Signature
        HEADER = 'Tiktok-Signature'
        FORMAT = /\At=(\d{1,12}),s=([0-9a-f]{64})\z/
        TOLERANCE = 5.minutes
        SEEN_KEY = 'INCLAMO_TIKTOK_COMMENTS_SIGNATURE::%<signature>s'

        module_function

        def valid?(header, body, secret: Tiktok.app_secret, now: Time.current)
          time, given = header.to_s.delete(' ').match(FORMAT)&.captures
          return false if given.nil? || secret.blank? || body.nil?
          return false if (now.to_i - time.to_i).abs > TOLERANCE.to_i

          ActiveSupport::SecurityUtils.secure_compare(sign(time, body, secret), given)
        end

        # Whether no delivery with this signature was taken before.
        def first_time?(header)
          ::Redis::Alfred.set(seen_key(header), '1', nx: true, ex: 2 * TOLERANCE.to_i).present?
        end

        # The delivery was not taken after all: TikTok sends it again.
        def forget(header)
          ::Redis::Alfred.delete(seen_key(header))
        end

        # Bytes, as they came: the body is never decoded or written anew first.
        def sign(time, body, secret)
          OpenSSL::HMAC.hexdigest('SHA256', secret, "#{time}.".b + body.to_s.b)
        end

        def seen_key(header)
          format(SEEN_KEY, signature: Digest::SHA256.hexdigest(header.to_s.delete(' ')))
        end
        private_class_method :seen_key
      end
    end
  end
end
