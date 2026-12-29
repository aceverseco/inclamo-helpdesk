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
      # What Google names when the fault is in our client and nobody can come in:
      # the operator is told (RefusedSettings).
      WRONG_CLIENT = %w[invalid_client unauthorized_client deleted_client redirect_uri_mismatch].freeze

      module_function

      # The token as Google wrote it; Refused when there is none.
      def identity_token(code)
        response = post(URI(GoogleSignIn.token_url), code: code, client_id: GoogleSignIn.client_id, client_secret: GoogleSignIn.client_secret,
                                                     redirect_uri: GoogleSignIn.redirect_uri, grant_type: 'authorization_code')
        refuse(response) unless response.is_a?(Net::HTTPOK)

        token = fields_of(response)['id_token']
        raise Refused, :answer_unreadable unless token.is_a?(String)

        RefusedSettings.taken(:google)
        token
      end

      def refuse(response)
        wrong = WRONG_CLIENT & [fields_of(response)['error']]
        RefusedSettings.refused(:google, wrong.first) if wrong.any?
        raise Refused, :google_refused
      end

      # Empty for an answer that does not read.
      def fields_of(response)
        fields = JSON.parse(response.body.to_s)
        fields.is_a?(Hash) ? fields : {}
      rescue JSON::ParserError
        {}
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
      private_class_method :refuse, :fields_of, :post
    end
  end
end
