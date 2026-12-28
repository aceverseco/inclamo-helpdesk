# frozen_string_literal: true

module Inclamo
  # The body of a request in a report to Sentry. Where SENTRY_DSN is set,
  # Chatwoot has Sentry send the request along with its error (unless
  # DISABLE_SENTRY_PII is set), and Sentry takes the body as it came, past
  # Rails' parameter filter: a shop's key or a password somebody has just typed
  # would leave the installation with it. So what the request log hides
  # (config.filter_parameters) is hidden in the report too, and a body that
  # cannot be read, or that Sentry cut short, is left out.
  module ReportedRequest
    LEFT_OUT = '[FILTERED]'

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
      request.data = without_secrets(request.data) if request && request.data.present?
      event
    end

    # `data`: a form as a Hash, any other body as text.
    def without_secrets(data)
      body = data.is_a?(String) ? JSON.parse(data) : data
      filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
      case body
      when Hash then filter.filter(body)
      when Array then filter.filter('list' => body)['list']
      else LEFT_OUT
      end
    rescue JSON::ParserError
      LEFT_OUT
    end
  end
end
