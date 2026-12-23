# frozen_string_literal: true

require 'net/http'

module Inclamo
  module Meta
    # One GET with a time limit for the whole of it and a limit to the size of
    # the answer. Redirects are not followed, and nothing is logged. The
    # address carries the proof of the app's secret, so the request goes past
    # whatever records HTTP calls (Uninstrumented).
    module Http
      MAX_ANSWER = 8.megabytes

      # [status, body]
      def self.get(uri, headers:, time_limit:)
        body = String.new
        request = Net::HTTP::Get.new(uri.request_uri, headers)
        # Net::HTTP allows its limit to each step anew: the connection, the
        # headers, every piece of the body. This one is for all of them.
        response = Timeout.timeout(time_limit) do
          connection(uri, time_limit).start do |http|
            Uninstrumented.request(http, request) { |answer| answer.read_body { |chunk| append(body, chunk) } }
          end
        end
        [response.code.to_i, body]
      rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, Net::HTTPBadResponse, Zlib::Error
        raise Error, Error::UNAVAILABLE
      end

      def self.connection(uri, time_limit)
        Net::HTTP.new(uri.host, uri.port).tap do |http|
          http.use_ssl = uri.scheme == 'https'
          http.open_timeout = time_limit
          http.read_timeout = time_limit
          http.write_timeout = time_limit
          # Net::HTTP repeats a GET that failed by itself: the time limit and
          # the count of calls would both be wrong.
          http.max_retries = 0
        end
      end

      def self.append(body, chunk)
        body << chunk
        raise Error, Error::UNAVAILABLE if body.bytesize > MAX_ANSWER
      end
      private_class_method :connection, :append
    end
  end
end
