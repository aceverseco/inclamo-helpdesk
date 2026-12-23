# frozen_string_literal: true

module Inclamo
  module Meta
    # Reads one page of a Graph listing. The token travels in a header, so no
    # address holds it. Meta's `paging.next` does hold it and is only looked
    # at: the next page is asked for by its cursor.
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
        query = { fields: fields, limit: PER_PAGE, after: after, appsecret_proof: proof(token) }.compact
        uri = URI("#{Meta.graph_url}/#{path}?#{URI.encode_www_form(query)}")
        headers = { 'Authorization' => "Bearer #{token}", 'Accept' => 'application/json' }
        status, body = Http.get(uri, headers: headers, time_limit: [time_limit, TIME_LIMIT].min)
        page_of(status, body)
      end

      private

      # Meta's proof that the caller holds the app's secret too; an app may be
      # set to refuse every call without it.
      def proof(token)
        OpenSSL::HMAC.hexdigest('SHA256', @app_secret, token) if @app_secret
      end

      def page_of(status, body)
        answer = parse(body)
        items = answer['data']
        raise Error.of(status, answer['error']) if status != 200 || answer.key?('error') || !items.is_a?(Array)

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
