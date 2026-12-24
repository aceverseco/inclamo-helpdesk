# frozen_string_literal: true

require 'openssl'

module Inclamo
  module TiktokShop
    # The two signatures of TikTok Shop, with the app secret as the key.
    #
    # A request to the open API carries `sign` in its query ("Sign your API
    # request"): the query parameters except `sign` and `access_token`, sorted
    # by name and written as {name}{value}, after the request path; then the
    # body as it is sent, unless the request is multipart/form-data; the
    # whole wrapped in the app secret on both sides and hashed with
    # HMAC-SHA256, in lower case hex. The access token travels in the
    # x-tts-access-token header and is not signed.
    #
    # A webhook from TikTok carries its signature in the Authorization header
    # (Webhooks overview, "Header and signature verification"): HMAC-SHA256 of
    # the app key followed by the raw body, in lower case hex, compared in
    # constant time before the body is parsed.
    module Signature
      UNSIGNED_PARAMETERS = %w[sign access_token].freeze

      module_function

      # `query` holds the parameters as they are sent, before URL encoding.
      # `body` is the exact string sent, or nil.
      def request(path:, query:, body: nil, multipart: false, secret: TiktokShop.app_secret)
        raise ArgumentError, 'the app secret is missing' if secret.blank?

        parameters = query.to_h.transform_keys(&:to_s).except(*UNSIGNED_PARAMETERS)
        input = path.to_s + parameters.keys.sort.map { |name| "#{name}#{parameters[name]}" }.join
        input += body.to_s if !multipart && body.present?
        hex(secret, "#{secret}#{input}#{secret}")
      end

      # Whether `authorization` is TikTok's signature of `raw_body`. A missing
      # header, a missing key or secret, or any other value is false.
      def webhook_valid?(raw_body:, authorization:, app_key: TiktokShop.app_key, secret: TiktokShop.app_secret)
        return false if app_key.blank? || secret.blank? || authorization.blank? || raw_body.nil?

        expected = webhook(raw_body: raw_body, app_key: app_key, secret: secret)
        ActiveSupport::SecurityUtils.secure_compare(expected, authorization.to_s.strip)
      end

      def webhook(raw_body:, app_key: TiktokShop.app_key, secret: TiktokShop.app_secret)
        # Bytes, as received: the body is never decoded or re-serialized first.
        hex(secret, app_key.to_s.b + raw_body.to_s.b)
      end

      def hex(secret, input)
        OpenSSL::HMAC.hexdigest('SHA256', secret.to_s, input.to_s)
      end
    end
  end
end
