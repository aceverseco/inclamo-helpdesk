# frozen_string_literal: true

module Inclamo
  # Net::HTTP's own #request, past any instrumentation prepended to it:
  # Sentry's (sentry-ruby's :http patch) records the query and the body on its
  # span wherever send_default_pii is on, as Chatwoot sets it unless
  # DISABLE_SENTRY_PII is. For requests whose address or body is a secret.
  module Uninstrumented
    # `http` is a started connection, so the request goes out at once.
    def self.request(http, request, &)
      method = http.method(:request)
      method = method.super_method while method.owner != ::Net::HTTP && method.super_method
      method.call(request, &)
    end
  end
end
