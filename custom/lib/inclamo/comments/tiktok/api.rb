# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # One call to TikTok API for Business and its answer ("API reference",
      # "Return codes"): JSON with TikTok's own `code`, which counts whatever the
      # HTTP status says, `message`, `request_id` and `data`. A code other than 0
      # becomes one of our errors, with TikTok's number and words. Nothing is
      # retried or logged here: a header or a body carries a token or the app's
      # secret, and a body may carry a comment.
      module Api
        TIME_LIMIT = 10 # seconds
        ERRORS = {
          # Too many requests.
          Error::Throttled => [40_016, 40_100, 40_132, 40_133],
          # An access or a refresh token that is empty, expired or not known, or an
          # authorization code that is not; 40131 is every refusal of the two token
          # calls, the app's own secret among them.
          SignInNeeded => [40_101, 40_102, 40_103, 40_104, 40_105, 40_106, 40_107, 40_110, 40_115, 40_131],
          ScopeMissing => [40_001, 40_118, 40_125],
          Error::NotFound => [40_007, 40_053]
        }.freeze
        # 50000 and up: TikTok's own failures, and its maintenance.
        FAILURES = 50_000

        module_function

        # `data` of the answer. Lists and objects in the query are JSON, as
        # TikTok's examples write them.
        def get(path, query: {}, access_token: nil, time_limit: TIME_LIMIT)
          uri = address(path)
          uri.query = URI.encode_www_form(query.compact.transform_values { |value| value.is_a?(Array) || value.is_a?(Hash) ? value.to_json : value })
          call(:get, uri, access_token: access_token, time_limit: time_limit)
        end

        def post(path, json:, access_token: nil, time_limit: TIME_LIMIT)
          call(:post, address(path), access_token: access_token, time_limit: time_limit, body: json.compact.to_json)
        end

        def address(path)
          URI.parse("#{Tiktok.api_url}/#{path}/")
        end

        def call(method, uri, access_token:, time_limit:, body: nil)
          headers = { 'accept' => 'application/json', 'content-type' => ('application/json' if body), 'access-token' => access_token }.compact
          data_of(Http.request(method, uri, headers: headers, body: body, time_limit: time_limit, service: 'TikTok'))
        end

        def data_of(response)
          status = response.code.to_i
          answer = parsed(response.body)
          return unreadable(status) unless answer.is_a?(Hash) && answer['code'].is_a?(Integer)
          return answer['data'].is_a?(Hash) ? answer['data'] : {} if answer['code'].zero? && status.between?(200, 299)

          code = answer['code']
          raise error_class(code, status).new("TikTok error #{code}", code: code, http_status: status, reason: answer['message'].to_s.strip.presence,
                                                                     trace_id: answer['request_id'].presence)
        end

        def unreadable(status)
          raise Error::Throttled.new('TikTok takes no more requests now', http_status: status) if status == 429
          raise Error::Unavailable.new("TikTok answered HTTP #{status}", http_status: status) if status >= 500

          raise Error::InvalidResponse.new("TikTok answered HTTP #{status} without a readable body", http_status: status)
        end

        def parsed(body)
          JSON.parse(body.to_s)
        rescue JSON::ParserError
          nil
        end

        # A code of a success that is not 0 (20001, a part was done) says nothing
        # certain about a call of ours.
        def error_class(code, status)
          known = ERRORS.find { |_error, codes| codes.include?(code) }&.first
          return known if known
          return Error::Throttled if status == 429
          return Error::Unavailable if code >= FAILURES || status >= 500

          code.between?(40_000, FAILURES - 1) ? Error::Refused : Error::InvalidResponse
        end
        private_class_method :address, :call, :data_of, :unreadable, :parsed, :error_class
      end
    end
  end
end
