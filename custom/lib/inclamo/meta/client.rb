# frozen_string_literal: true

module Inclamo
  module Meta
    # Asks Graph. The token a call is made with travels in a header, so no
    # address holds it. Meta's `paging.next` does hold it and is only looked
    # at: the next page is asked for by its cursor. Two calls have a token
    # among their parameters, the token they are about, and Meta documents no
    # other place for it than the address: `input_token` of debug_token, and
    # the exchange of a login's token, which takes the app's secret there too.
    class Client
      TIME_LIMIT = 10 # seconds
      PER_PAGE = 50

      # `after` is the cursor of the next page, nil when this is the last one.
      # A page may be short or empty and still have a next one.
      Page = Struct.new(:items, :after, keyword_init: true)

      def initialize(app_secret: Meta.app_secret)
        @app_secret = app_secret
      end

      def page(path, fields:, token:, after: nil, time_limit: TIME_LIMIT)
        page_of(object(path, params: { fields: fields, limit: PER_PAGE, after: after }.compact, token: token, time_limit: time_limit))
      end

      # Meta's answer to a GET as it is, a Hash. Without a `token` the
      # parameters say who asks.
      def object(path, params: {}, token: nil, time_limit: TIME_LIMIT)
        query = params.merge(proof(token))
        uri = URI("#{Meta.graph_url}/#{path}#{"?#{URI.encode_www_form(query)}" if query.any?}")
        answer_of(*Http.get(uri, headers: headers(token), time_limit: [time_limit, TIME_LIMIT].min))
      end

      # Meta's answer to a POST of these parameters, a Hash.
      def post(path, params:, token:, time_limit: TIME_LIMIT)
        answer_of(*Http.post(URI("#{Meta.graph_url}/#{path}"), form: params.merge(proof(token)), headers: headers(token),
                                                               time_limit: [time_limit, TIME_LIMIT].min))
      end

      # Meta's answer to a DELETE, a Hash.
      def delete(path, token:, time_limit: TIME_LIMIT)
        uri = URI("#{Meta.graph_url}/#{path}")
        query = proof(token)
        uri.query = URI.encode_www_form(query) if query.any?
        answer_of(*Http.delete(uri, headers: headers(token), time_limit: [time_limit, TIME_LIMIT].min))
      end

      private

      # Chatwoot stores whatever token it is given. An empty one makes a call of
      # nobody's, and one with a line break no call at all.
      def headers(token)
        raise Error, Error::RECONNECT if token && (token.blank? || token.match?(/[\r\n]/))

        { 'Authorization' => ("Bearer #{token}" if token), 'Accept' => 'application/json' }.compact
      end

      # Meta's proof that the caller holds the app's secret too; an app may be
      # set to refuse every call without it. The app's own token is the secret.
      def proof(token)
        return {} if @app_secret.nil? || token.nil? || token.end_with?("|#{@app_secret}")

        { appsecret_proof: OpenSSL::HMAC.hexdigest('SHA256', @app_secret, token) }
      end

      def answer_of(status, body)
        answer = parse(body)
        raise Error.of(status, answer['error']) if status != 200 || answer.key?('error')

        answer
      end

      def page_of(answer)
        items = answer['data']
        raise Error, Error::UNAVAILABLE unless items.is_a?(Array)

        paging = answer['paging']
        after = paging.dig('cursors', 'after') if paging.is_a?(Hash) && paging['next'].present?
        Page.new(items: items.grep(Hash), after: after.presence)
      end

      def parse(body)
        answer = JSON.parse(body.force_encoding(Encoding::UTF_8).scrub)
        answer.is_a?(Hash) ? answer : {}
      rescue JSON::ParserError
        {}
      end
    end
  end
end
