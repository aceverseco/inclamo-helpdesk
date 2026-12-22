# frozen_string_literal: true

require 'net/http'

module Inclamo
  module TiktokShop
    # One request with a time limit, and transport failures turned into our
    # errors. A failure while connecting means the request was never sent; a
    # failure once it is on its way leaves open whether TikTok acted on it.
    # Nothing is logged here: the address carries the signature and, for the
    # token calls, the app secret, the authorization code or the refresh
    # token, and a body may carry a buyer's message. For the same reason the
    # request goes to Net::HTTP's own #request, past any instrumentation
    # prepended to it: Sentry's (sentry-ruby's :http patch) records the query
    # and the body on its span wherever send_default_pii is on, as Chatwoot
    # sets it unless DISABLE_SENTRY_PII is.
    module Http
      METHODS = { get: Net::HTTP::Get, post: Net::HTTP::Post }.freeze

      def self.request(method, uri, headers: {}, body: nil, time_limit: 10)
        raise Error::Timeout, 'TikTok Shop did not answer within the time limit' if time_limit <= 0

        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = time_limit
        http.read_timeout = time_limit
        http.write_timeout = time_limit
        request = METHODS.fetch(method).new(uri.request_uri)
        headers.each { |name, value| request[name] = value }
        request.body = body unless body.nil?
        connect(http)
        begin
          uninstrumented(http).call(request)
        rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout
          raise Error::Timeout, 'TikTok Shop did not answer within the time limit'
        rescue SocketError, SystemCallError, OpenSSL::SSL::SSLError, EOFError, IOError => e
          raise Error::Unavailable, "could not reach TikTok Shop: #{e.class}"
        ensure
          http.finish if http.started?
        end
      end

      def self.connect(http)
        http.start
      rescue Net::OpenTimeout, SocketError, SystemCallError, OpenSSL::SSL::SSLError, EOFError, IOError => e
        raise Error::Unreachable, "could not reach TikTok Shop: #{e.class}"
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
