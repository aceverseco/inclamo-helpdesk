# frozen_string_literal: true

require 'securerandom'

module Inclamo
  module TiktokShop
    # Signed calls to TikTok Shop's open API for one connected shop. Each
    # method is one request as TikTok's reference page describes it and
    # returns the answer's `data`, a Hash with TikTok's own field names;
    # what to make of them is the caller's. Nothing is retried: a send that
    # timed out may have been delivered.
    #
    # The common parameters (Common parameters): `app_key`, `timestamp` (10
    # digits, seconds) and `sign` in the query, `shop_cipher` in the query of
    # every shop call, the access token in `x-tts-access-token`, JSON bodies
    # with `content-type: application/json`.
    class Client
      DEFAULT_TIME_LIMIT = 10 # seconds

      # TikTok's business codes, as its reference pages list them. The pages
      # saved with this source do not list the common error codes; the 105xxx
      # family is taken as an authorization failure, together with HTTP 401.
      INTERNAL_CODES = [36_009_003, 45_101_001, 45_101_008, 10_006_402].freeze
      THROTTLED_CODES = [36_009_002].freeze
      QUOTA_CODES = [45_101_004].freeze
      # Record not found; product does not exist, is not listed in the shop or
      # is not available in its current status; order does not belong to the seller.
      NOT_FOUND_CODES = [45_101_003, 12_019_150, 12_052_032, 12_052_048, 12_052_260, 12_052_901, 21_008_111].freeze
      SENSITIVE_CONTENT_CODE = 45_101_006
      CONVERSATION_CLOSED_CODE = 45_109_001
      UNAUTHORIZED_CODES = (105_000..105_999)

      def self.for_connection(connection, **)
        new(access_token: connection.access_token, shop_cipher: connection.shop_cipher, **)
      end

      def initialize(access_token:, shop_cipher: nil, app_key: TiktokShop.app_key, app_secret: TiktokShop.app_secret,
                     base_url: TiktokShop.api_base_url, time_limit: DEFAULT_TIME_LIMIT, clock: -> { Time.now.to_i })
        raise Error::NotConfigured, 'TikTok Shop is not configured on this installation' if app_key.blank? || app_secret.blank?
        raise Error::NotConfigured, 'the connection holds no access token' if access_token.blank?

        @access_token = access_token
        @shop_cipher = shop_cipher
        @app_key = app_key
        @app_secret = app_secret
        @base_url = base_url
        @time_limit = time_limit
        @clock = clock
      end

      # --- Authorization -------------------------------------------------

      # Get Authorized Shops: the shops this token may act for, each with its
      # `cipher`. Not a shop call: no shop_cipher.
      def authorized_shops
        request(:get, '/authorization/202309/shops', shop: false)
      end

      # --- Customer Service ----------------------------------------------

      # Get Conversations: `page_size` 1-20.
      def conversations(page_size: 20, page_token: nil, locale: nil)
        request(:get, '/customer_service/202309/conversations',
                query: { page_size: page_size, page_token: page_token, locale: locale })
      end

      # Get Conversation: one conversation with its participants (the buyer's
      # `user_id`, `nickname`, `avatar`).
      def conversation(conversation_id)
        request(:get, "/customer_service/202601/conversations/#{segment(conversation_id)}")
      end

      # Get Conversation Messages: `page_size` 1-10, newest first by default.
      def conversation_messages(conversation_id, page_size: 10, page_token: nil, sort_order: nil, sort_field: nil, locale: nil)
        request(:get, "/customer_service/202309/conversations/#{segment(conversation_id)}/messages",
                query: { page_size: page_size, page_token: page_token, sort_order: sort_order, sort_field: sort_field, locale: locale })
      end

      # Send Message (202606, which takes `sender_role`). `content` is the
      # object of the message type, for example {content: "..."} for TEXT or
      # {product_id: "..."} for PRODUCT_CARD; it is sent JSON-serialized, as
      # TikTok asks. `sender_role` is ROBOT for the AI agent and
      # CUSTOMER_SERVICE for a person.
      def send_message(conversation_id, type:, content:, sender_role: nil)
        body = { type: type, content: content.is_a?(String) ? content : content.to_json, sender_role: sender_role }.compact
        request(:post, "/customer_service/202606/conversations/#{segment(conversation_id)}/messages", body: body)
      end

      # Mark Buyer Messages as Read: every message the buyer has sent in the
      # conversation so far. TikTok suggests it before a reply.
      def mark_messages_read(conversation_id)
        request(:post, "/customer_service/202309/conversations/#{segment(conversation_id)}/messages/read", body: {})
      end

      # Upload Buyer Messages Image: multipart, the file in the field `data`
      # (jpg, gif, webp or png, at most 10 MB). Answers `url`, `width`, `height`.
      def upload_image(bytes, filename:, content_type:)
        boundary = "inclamo-#{SecureRandom.hex(12)}"
        body = multipart(boundary, bytes, filename, content_type)
        request(:post, '/customer_service/202309/images/upload', multipart: { boundary: boundary, body: body })
      end

      # --- Orders and fulfillment ----------------------------------------

      # Get Order List: the buyer's orders, newest first. `page_size` 1-100.
      def order_list(buyer_user_id:, page_size: 10, page_token: nil, sort_field: 'create_time', sort_order: 'DESC')
        raise ArgumentError, 'a buyer is required' if buyer_user_id.blank?

        request(:post, '/order/202309/orders/search',
                query: { page_size: page_size, page_token: page_token, sort_field: sort_field, sort_order: sort_order },
                body: { buyer_user_id: buyer_user_id.to_s })
      end

      # Get Order Detail: 1 to 50 orders by id.
      def order_detail(order_ids)
        ids = Array(order_ids).map(&:to_s).reject(&:blank?)
        raise ArgumentError, 'between 1 and 50 order ids' if ids.empty? || ids.size > 50

        request(:get, '/order/202507/orders', query: { ids: ids.join(',') })
      end

      # Get Order Tracking: the order's tracking events.
      def order_tracking(order_id)
        request(:get, "/fulfillment/202309/orders/#{segment(order_id)}/tracking")
      end

      # --- Returns and refunds --------------------------------------------

      # Search Returns (202610): the returns, refunds, replacements and
      # exchanges of the orders named. `page_size` 10-50.
      def search_returns(order_ids:, page_size: 50, page_token: nil, sort_field: 'create_time', sort_order: 'DESC')
        request(:post, '/return_refund/202610/returns/search',
                query: { page_size: page_size, page_token: page_token, sort_field: sort_field, sort_order: sort_order },
                body: { order_ids: ids_of(order_ids) })
      end

      # Search Cancellations (202602): the cancellations of the orders named.
      # `page_size` 1-50.
      def search_cancellations(order_ids:, page_size: 50, page_token: nil, sort_field: 'create_time', sort_order: 'DESC')
        request(:post, '/return_refund/202602/cancellations/search',
                query: { page_size: page_size, page_token: page_token, sort_field: sort_field, sort_order: sort_order },
                body: { order_ids: ids_of(order_ids) })
      end

      # --- Products ------------------------------------------------------

      # Get Product: one product with its SKUs, prices and stock.
      def product(product_id)
        request(:get, "/product/202309/products/#{segment(product_id)}")
      end

      # Search Products: `filters` are the body's fields (status, seller_skus,
      # update_time_ge, ...). `page_size` 1-100.
      def search_products(page_size: 10, page_token: nil, **filters)
        request(:post, '/product/202502/products/search',
                query: { page_size: page_size, page_token: page_token }, body: filters.compact)
      end

      # TikTok's answer as one Hash: its `data`, or the error its `code` names.
      def self.data_of(response)
        payload = parse(response)
        code = payload['code']
        status = response.code.to_i
        return payload['data'] || {} if status.between?(200, 299) && code.to_i.zero? && !code.nil?

        raise error_for(status, code&.to_i, payload)
      end

      def self.parse(response)
        payload = JSON.parse(response.body.to_s)
        raise JSON::ParserError, 'not an object' unless payload.is_a?(Hash)

        payload
      rescue JSON::ParserError
        raise Error::Unavailable.new("TikTok Shop answered #{response.code}", http_status: response.code.to_i) if response.code.to_i >= 500
        raise Error::Throttled.new('TikTok Shop throttled the request', http_status: 429) if response.code.to_i == 429
        raise Error::Unauthorized.new('TikTok Shop refused the token', http_status: 401) if response.code.to_i == 401

        raise Error::InvalidResponse.new("TikTok Shop's answer could not be read", http_status: response.code.to_i)
      end

      def self.error_for(status, code, payload)
        details = { code: code, request_id: payload['request_id'], http_status: status }
        message = "TikTok Shop answered #{code || status}: #{payload['message'].to_s.first(200)}"
        klass = if status == 429 || THROTTLED_CODES.include?(code) then Error::Throttled
                elsif QUOTA_CODES.include?(code) then Error::QuotaExceeded
                elsif status == 401 || UNAUTHORIZED_CODES.cover?(code) then Error::Unauthorized
                elsif code == SENSITIVE_CONTENT_CODE then Error::SensitiveContent
                elsif code == CONVERSATION_CLOSED_CODE then Error::ConversationClosed
                elsif NOT_FOUND_CODES.include?(code) then Error::NotFound
                elsif status >= 500 || INTERNAL_CODES.include?(code) then Error::Unavailable
                else Error::Refused
                end
        klass.new(message, **details)
      end

      private

      def request(method, path, query: {}, body: nil, shop: true, multipart: nil)
        params = { app_key: @app_key, timestamp: @clock.call.to_i }
        params[:shop_cipher] = @shop_cipher if shop && @shop_cipher.present?
        params.merge!(query.compact)
        params = params.transform_values(&:to_s)

        sent = multipart ? multipart[:body] : body&.to_json
        params[:sign] = Signature.request(path: path, query: params, body: sent, multipart: multipart.present?, secret: @app_secret)
        uri = URI.parse("#{@base_url}#{path}?#{URI.encode_www_form(params)}")
        self.class.data_of(Http.request(method, uri, headers: headers(multipart), body: sent, time_limit: @time_limit))
      end

      def headers(multipart)
        content_type = multipart ? "multipart/form-data; boundary=#{multipart[:boundary]}" : 'application/json'
        { 'x-tts-access-token' => @access_token, 'content-type' => content_type, 'accept' => 'application/json' }
      end

      # An id in the path: digits as TikTok gives them, nothing that could
      # change the path.
      def segment(id)
        value = id.to_s
        raise ArgumentError, "not an id: #{value.first(40).inspect}" unless value.match?(/\A[A-Za-z0-9_-]{1,64}\z/)

        value
      end

      def ids_of(order_ids)
        ids = Array(order_ids).map(&:to_s).reject(&:blank?)
        raise ArgumentError, 'at least one order id' if ids.empty?

        ids
      end

      def multipart(boundary, bytes, filename, content_type)
        safe_name = filename.to_s.gsub(/[^A-Za-z0-9._-]/, '_').presence || 'image'
        head = "--#{boundary}\r\nContent-Disposition: form-data; name=\"data\"; filename=\"#{safe_name}\"\r\n" \
               "Content-Type: #{content_type}\r\n\r\n"
        head.b + bytes.to_s.b + "\r\n--#{boundary}--\r\n".b
      end
    end
  end
end
