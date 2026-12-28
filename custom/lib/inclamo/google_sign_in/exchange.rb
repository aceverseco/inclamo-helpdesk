# frozen_string_literal: true

require 'net/http'

module Inclamo
  module GoogleSignIn
    # The authorization code of an answer for Google's identity token, asked of
    # Google by this server. The request holds the client's secret and the code
    # and the answer names the person, so nothing of either is logged and the
    # request goes past whatever records HTTP calls (Uninstrumented).
    module Exchange
      TIME_LIMIT = 10
      # The ways a call ends without an answer.
      NO_ANSWER = [Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, Net::HTTPBadResponse,
                   Net::ProtocolError, Zlib::Error].freeze

      module_function

      # The token as Google wrote it; Refused when there is none.
      def identity_token(code)
        response = post(URI(GoogleSignIn.token_url), code: code, client_id: GoogleSignIn.client_id, client_secret: GoogleSignIn.client_secret,
                                                     redirect_uri: GoogleSignIn.redirect_uri, grant_type: 'authorization_code')
        raise Refused, :google_refused unless response.is_a?(Net::HTTPOK)

        answer = JSON.parse(response.body.to_s)
        token = answer['id_token'] if answer.is_a?(Hash)
        token.is_a?(String) ? token : raise(Refused, :answer_unreadable)
      rescue JSON::ParserError
        raise Refused, :answer_unreadable
      end

      # One limit for the whole call: Net::HTTP allows its own to each step
      # anew. A redirect is not followed.
      def post(uri, form)
        request = Net::HTTP::Post.new(uri.request_uri, 'Accept' => 'application/json')
        request.set_form_data(form)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = http.read_timeout = http.write_timeout = TIME_LIMIT
        Timeout.timeout(TIME_LIMIT) { http.start { |connection| Uninstrumented.request(connection, request) } }
      rescue *NO_ANSWER
        raise Refused, :google_unreachable
      end
      private_class_method :post
    end
  end
end
