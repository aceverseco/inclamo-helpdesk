# frozen_string_literal: true

module Inclamo
  # The request in a report to Sentry. Where SENTRY_DSN is set, Chatwoot has
  # Sentry send the request along with its error (unless DISABLE_SENTRY_PII is
  # set), and Sentry takes the body, the query of the address and the cookies as
  # they came, past Rails' parameter filter: a shop's key or a password somebody
  # has just typed, or the code a platform sent a seller back with, would leave
  # the installation with it. So what the request log hides
  # (config.filter_parameters) is hidden in the report too, also in the address
  # of the page before; and what cannot be read, or what Sentry cut short, is
  # left out.
  module ReportedRequest
    LEFT_OUT = '[FILTERED]'
    PAGE_BEFORE = 'Referer'

    # Sees every report, those of a request's duration included, before it is sent.
    PROCESSOR = ->(event, _hint) { hide_secrets(event) }

    module_function

    # Called where Sentry is loaded (custom/config/overlay.rb), again after
    # every code reload.
    def install
      return if ::Sentry::Scope.global_event_processors.include?(PROCESSOR)

      ::Sentry.add_global_event_processor(&PROCESSOR)
    end

    def hide_secrets(event)
      request = event.request
      return event unless request

      request.data = without_secrets(request.data) if request.data.present?
      request.query_string = query_without_secrets(request.query_string) if request.query_string.present?
      request.cookies = filter.filter(request.cookies) if request.cookies.present?
      before = request.headers.to_h[PAGE_BEFORE]
      request.headers[PAGE_BEFORE] = address_without_secrets(before) if before
      event
    end

    # `data`: a form as a Hash, any other body as text.
    def without_secrets(data)
      body = data.is_a?(String) ? JSON.parse(data) : data
      case body
      when Hash then filter.filter(body)
      when Array then filter.filter('list' => body)['list']
      else LEFT_OUT
      end
    rescue JSON::ParserError
      LEFT_OUT
    end

    # A query that cannot be read is refused by Rails too.
    def query_without_secrets(query)
      filter.filter(Rack::Utils.parse_nested_query(query)).to_query
    rescue StandardError
      LEFT_OUT
    end

    def address_without_secrets(address)
      page, query = address.split('?', 2)
      query ? "#{page}?#{query_without_secrets(query)}" : address
    end

    def filter
      ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    end
  end
end
