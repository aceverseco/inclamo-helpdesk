# frozen_string_literal: true

require 'net/http'

module Inclamo
  module Marketplaces
    # One request with a time limit for the whole of it and a limit to the size
    # of the answer, and transport failures turned into our errors. A failure
    # while connecting means the request was never sent; a failure once it is
    # on its way leaves open whether the platform acted on it. Redirects are
    # not followed. Nothing is logged here: a header carries the shop's key and
    # a body a buyer's message. For the same reason the request goes past
    # whatever records HTTP calls (Uninstrumented).
    module Http
      METHODS = { get: Net::HTTP::Get, post: Net::HTTP::Post, put: Net::HTTP::Put }.freeze
      TIME_LIMIT = 10 # seconds
      SIZE_LIMIT = 5.megabytes

      UNREADABLE = [Net::ProtocolError, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError, Zlib::Error].freeze
      BROKEN_OFF = [SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError].freeze

      # An escape in JSON: two halves that make one character together, a half
      # without its other one (kept as the group), or any other.
      ESCAPE = /\\u[dD][89abAB]\h\h\\u[dD][c-fC-F]\h\h|(\\u[dD][89a-fA-F]\h\h)|\\./

      # `headers` by their names in small letters.
      Answer = Data.define(:status, :headers, :body) do
        def success?
          status.between?(200, 299)
        end

        # The body as JSON: an object or a list.
        def json
          value = JSON.parse(whole(body.dup.force_encoding(Encoding::UTF_8).scrub))
          return value if value.is_a?(Hash) || value.is_a?(Array)

          raise JSON::ParserError, 'neither an object nor a list'
        rescue JSON::ParserError
          raise Error::InvalidResponse.new("the platform's answer could not be read", http_status: status), cause: nil
        end

        # The seconds the platform asks to wait, or nil.
        def retry_after
          value = headers['retry-after'].to_s.strip
          return value.to_i if value.match?(/\A\d+\z/)

          [(Time.httpdate(value) - Time.current).ceil, 0].max
        rescue ArgumentError
          nil
        end

        def inspect
          "#<#{self.class.name} status=#{status}>"
        end
        alias_method :to_s, :inspect

        private

        # A text cut in the middle of an emoji holds half a character, for which
        # the parser refuses the whole answer, and with it everybody else's
        # messages. The half becomes the sign for what cannot be read.
        def whole(text)
          text.gsub(ESCAPE) { |escape| Regexp.last_match(1) ? '\ufffd' : escape }
        end
      end

      def self.request(method, uri, headers: {}, body: nil, time_limit: TIME_LIMIT, size_limit: SIZE_LIMIT)
        raise Error::Unreachable, 'no time was left for the request' unless time_limit.positive?

        connected = false
        request = build(method, uri, headers, body)
        # Net::HTTP allows its limit to each step anew; this one is for all of them.
        ::Timeout.timeout(time_limit) do
          connection(uri, time_limit).start do |http|
            connected = true
            answer(http, request, size_limit)
          end
        end
      rescue ::Timeout::Error, *UNREADABLE, *BROKEN_OFF => e
        # The cause may name the address or what was read: it stays out of reports.
        raise failure(e, connected), cause: nil
      end

      def self.build(method, uri, headers, body)
        METHODS.fetch(method).new(uri.request_uri).tap do |request|
          headers.each { |name, value| request[name] = value }
          request.body = body unless body.nil?
        end
      end

      def self.connection(uri, time_limit)
        Net::HTTP.new(uri.hostname, uri.port).tap do |http|
          http.use_ssl = uri.scheme == 'https'
          http.open_timeout = time_limit
          http.read_timeout = time_limit
          http.write_timeout = time_limit
          # Net::HTTP repeats a request that failed by itself: a call would be
          # made that nobody counted.
          http.max_retries = 0
          # A body cut short is a failure, not an answer.
          http.ignore_eof = false
        end
      end

      def self.answer(http, request, size_limit)
        body = +''
        response = Uninstrumented.request(http, request) do |started|
          started.read_body do |chunk|
            body << chunk
            raise Error::InvalidResponse, 'the answer is larger than allowed' if body.bytesize > size_limit
          end
        end
        Answer.new(status: response.code.to_i, headers: response.each_header.to_h, body: body)
      end

      def self.failure(error, connected)
        return Error::Unreachable.new("no connection to the platform: #{error.class}") unless connected

        case error
        when ::Timeout::Error then Error::Timeout.new('the platform did not answer within the time limit')
        when *UNREADABLE then Error::InvalidResponse.new("the platform's answer could not be read: #{error.class}")
        else Error::Unavailable.new("the connection to the platform broke off: #{error.class}")
        end
      end
      private_class_method :build, :connection, :answer, :failure
    end
  end
end
