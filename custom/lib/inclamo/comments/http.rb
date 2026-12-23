# frozen_string_literal: true

require 'net/http'

module Inclamo
  module Comments
    # One request to Meta with a time limit, and transport failures turned into
    # our errors. A failure while connecting means the request was never sent; a
    # failure once it is on its way leaves open whether Meta acted on it.
    # Nothing is logged here: the address carries the Page's token, and a body
    # may carry a comment. For the same reason the request goes to Net::HTTP's
    # own #request, past any instrumentation prepended to it: Sentry's
    # (sentry-ruby's :http patch) records the query and the body on its span
    # wherever send_default_pii is on, as Chatwoot sets it unless
    # DISABLE_SENTRY_PII is.
    module Http
      METHODS = { get: Net::HTTP::Get, post: Net::HTTP::Post, delete: Net::HTTP::Delete }.freeze

      # service: who is asked, for the words of an error.
      def self.request(method, uri, headers: {}, body: nil, time_limit: 10, service: 'Meta')
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = time_limit
        http.read_timeout = time_limit
        http.write_timeout = time_limit
        # Net::HTTP repeats a request it takes for safe to repeat, a DELETE too.
        http.max_retries = 0
        request = METHODS.fetch(method).new(uri.request_uri)
        headers.each { |name, value| request[name] = value }
        request.body = body unless body.nil?
        connect(http, service)
        begin
          uninstrumented(http).call(request)
        rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout
          raise Error::Timeout, "#{service} did not answer within the time limit"
        rescue SocketError, SystemCallError, OpenSSL::SSL::SSLError, EOFError, IOError => e
          raise Error::Unavailable, "could not reach #{service}: #{e.class}"
        ensure
          http.finish if http.started?
        end
      end

      def self.connect(http, service)
        http.start
      rescue Net::OpenTimeout, SocketError, SystemCallError, OpenSSL::SSL::SSLError, EOFError, IOError => e
        raise Error::Unreachable, "could not reach #{service}: #{e.class}"
      end

      # The connection's #request as Net::HTTP itself defines it. The
      # connection is started, so it sends at once.
      def self.uninstrumented(http)
        method = http.method(:request)
        method = method.super_method while method.owner != ::Net::HTTP && method.super_method
        method
      end
      private_class_method :connect, :uninstrumented
    end
  end
end
