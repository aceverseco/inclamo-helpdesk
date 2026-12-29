# frozen_string_literal: true

# The helpdesk's own limit on the website widget's requests for a voice
# session (docs/website-widget.md, Voice), as a Rack::Attack rule beside
# Chatwoot's widget throttles and keyed as they key theirs: one count per
# network address and website token. The address is the one the controller
# passes on to the AI service (request.remote_ip, as Chatwoot's initializer
# defines it for its own rules), and an IPv6 one counts by its network
# (Inclamo::VisitorNetwork). Every request counts, whatever its answer,
# and a request over the limit is answered 429 `rate_limited` with
# `retry_after`, the answer the widget reads for a cap, before the controller
# holds a thread for it or the AI service spends a session on it. The limit
# per merchant and the overall one stay with the AI service.
#
# The default, LIMIT requests in PERIOD seconds, is a first guess to be
# checked against real traffic; the operator may change the count. Like every
# Rack::Attack rule it follows the installation's ENABLE_RACK_ATTACK and its
# list of trusted addresses.
module Inclamo::WebsiteWidget::VoiceLimit
  NAME = 'inclamo/widget/voice_sessions'
  PATH = '/api/v1/widget/inclamo/voice_sessions'
  VARIABLE = 'INCLAMO_WIDGET_VOICE_SESSION_LIMIT'
  LIMIT = 6
  PERIOD = 600

  module_function

  # Called once per process (custom/config/overlay.rb).
  def install
    return if Rack::Attack.throttles.key?(NAME)

    Rack::Attack.throttle(NAME, limit: ->(_) { limit }, period: PERIOD) do |request|
      next unless request.post? && request.path_without_extensions == PATH

      # As Chatwoot reads it for its widget throttles: the query wins, as in the controller.
      token = ActionDispatch::Request.new(request.env).params['website_token'].presence
      "#{Inclamo::VisitorNetwork.of(request)}:#{token}" if token.is_a?(String)
    end

    others = Rack::Attack.throttled_responder
    Rack::Attack.throttled_responder = lambda do |request|
      request.env['rack.attack.matched'] == NAME ? refuse(request) : others.call(request)
    end
  end

  def limit
    value = Integer(ENV.fetch(VARIABLE, '').strip, 10, exception: false)
    value&.positive? ? value : LIMIT
  end

  def refuse(request)
    match = request.env['rack.attack.match_data']
    retry_after = match[:period] - (match[:epoch_time] % match[:period])
    body = { error: 'rate_limited', message: Api::V1::Widget::Inclamo::VoiceSessionsController::MESSAGES.fetch('rate_limited'),
             retry_after: retry_after }
    [429, { 'content-type' => 'application/json; charset=utf-8', 'cache-control' => 'no-store', 'retry-after' => retry_after.to_s },
     [body.to_json]]
  end
end
