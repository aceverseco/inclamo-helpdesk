# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # Everything that can go wrong between us and TikTok Shop. `code` is
    # TikTok's business code when it gave one, `request_id` its id of the
    # request for TikTok's support, `http_status` the HTTP status. No error
    # carries a token, a secret or the address of the request.
    # `outcome_unknown?` says whether TikTok may have acted on the request.
    class Error < StandardError
      attr_reader :code, :request_id, :http_status

      def initialize(message = nil, code: nil, request_id: nil, http_status: nil)
        super(message)
        @code = code
        @request_id = request_id
        @http_status = http_status
      end

      def outcome_unknown?
        false
      end

      # The installation has no TikTok Shop app, or the connection holds no token.
      class NotConfigured < Error; end

      # TikTok did not answer within the time limit.
      class Timeout < Error
        def outcome_unknown?
          true
        end
      end

      # The connection failed, TikTok answered with a server error or an
      # internal error code; it may be tried again later.
      class Unavailable < Error
        def outcome_unknown?
          true
        end
      end

      # No connection could be opened: the request was never sent.
      class Unreachable < Unavailable
        def outcome_unknown?
          false
        end
      end

      # Too many requests now (HTTP 429, code 36009002): try again later.
      class Throttled < Error; end

      # The daily quota of the Customer Service API is used up (45101004).
      class QuotaExceeded < Throttled; end

      # The access token was refused or has expired, or the authorization was
      # cancelled: the connection needs a new token or a new authorization.
      class Unauthorized < Error; end

      # The record does not exist or does not belong to the shop.
      class NotFound < Error; end

      # TikTok refused a message for sensitive content (45101006).
      class SensitiveContent < Error; end

      # TikTok's conversation rules forbid sending now (45109001), for example
      # a conversation whose messaging window has closed.
      class ConversationClosed < Error; end

      # Any other refusal, with TikTok's code and message.
      class Refused < Error; end

      # The answer could not be read as TikTok's JSON.
      class InvalidResponse < Unavailable; end
    end
  end
end
