# frozen_string_literal: true

module Inclamo
  module Provisioning
    # One request of the helpdesk to the store app: a store's key
    # (Shopify::AppKey) or the state of a website account
    # (WebsiteAccountNotices::Telling). It is signed as the app signs its
    # provisioning calls, with the same secret: Signature over the path as
    # sent, the app's prefix included.
    #
    # Sent through Chatwoot's SSRF filter, without following a redirect. Answers
    # an Answer for whatever the app says, and raises NotAnswered when it says
    # nothing in time. What an answer means, and what is kept of a request, is
    # the caller's.
    class AppRequest
      # No answer. The message is the class of what went wrong: the text of that
      # may name the address.
      class NotAnswered < StandardError; end

      MAX_ANSWER = 64 * 1024
      CODE = /\A[a-z0-9_]{1,40}\z/

      # `fields` are the body's, none when it is no JSON object or is too long;
      # `code` is the refusal's own, and `retry_after` the seconds it asks to
      # wait, each nil when there is none that reads.
      Answer = Data.define(:status, :fields, :code, :retry_after)

      # How host names are resolved; replaced in specs.
      def self.resolver
        SsrfFilter::DEFAULT_RESOLVER
      end

      # `time_limit` is in seconds, for the whole of the answer.
      def initialize(method:, url:, body:, request_id:, timestamp: Time.now.to_i, time_limit: 10, resolver: self.class.resolver) # rubocop:disable Metrics/ParameterLists
        @method = method
        @uri = URI.parse(url)
        @body = body
        @request_id = request_id
        @timestamp = timestamp
        @time_limit = time_limit
        @resolver = resolver
      end

      def call
        response = deliver
        fields = parse(response.body.to_s)
        Answer.new(status: response.code.to_i, fields: fields, code: code_of(fields['error']), retry_after: seconds(response['Retry-After']))
      end

      private

      def deliver
        sent = headers
        Timeout.timeout(@time_limit) { transport(sent) }
      rescue StandardError => e
        raise NotAnswered, e.class.name
      end

      # The current secret signs; the previous one, kept while the app is
      # switched over, only checks the app's calls.
      def headers
        {
          'Content-Type' => 'application/json', 'Accept' => 'application/json',
          'X-Inclamo-Timestamp' => @timestamp.to_s, 'X-Inclamo-Request-Id' => @request_id,
          'X-Inclamo-Signature' => Signature.sign(Provisioning.secrets.first, timestamp: @timestamp, request_id: @request_id,
                                                                              method: @method, path: @uri.path, body: @body)
        }
      end

      # Never follows a redirect. Where Chatwoot may reach private networks
      # (a test stack), the address is called directly, as SafeFetch does there.
      def transport(headers)
        return private_network(headers) if SafeFetch.allow_private_network?

        options = SafeFetch::RequestOptions.new(url: @uri.to_s, method: @method, body: @body, headers: headers, resolver: @resolver,
                                                open_timeout: @time_limit, read_timeout: @time_limit, validate_content_type: false)
        SsrfFilter.public_send(options.method, options.url, **options.request_options, max_redirects: 0, allow_unfollowed_redirects: true)
      end

      def private_network(headers)
        Net::HTTP.start(@uri.hostname, @uri.port, use_ssl: @uri.scheme == 'https', open_timeout: @time_limit, read_timeout: @time_limit) do |http|
          http.send_request(@method.to_s.upcase, @uri.request_uri, @body, headers)
        end
      end

      def parse(text)
        data = text.bytesize <= MAX_ANSWER ? JSON.parse(text) : nil
        data.is_a?(Hash) ? data : {}
      rescue JSON::ParserError, EncodingError
        {}
      end

      # A text of JSON may hold bytes that are no letters of any alphabet.
      def code_of(value)
        value if value.is_a?(String) && value.valid_encoding? && CODE.match?(value)
      end

      def seconds(value)
        number = Integer(value.to_s.strip, 10, exception: false)
        number if number&.positive?
      end
    end
  end
end
