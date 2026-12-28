# frozen_string_literal: true

module Inclamo
  module WebsiteSignUp
    # How many attempts to sign up one network address may make, as a
    # Rack::Attack rule next to that of signing in with Google
    # (GoogleSignIn::Limits), which stays as it is. An attempt over the limit
    # reaches neither the captcha nor Google: the page is shown again and says
    # when to come back. The visitor's address is the one Rails reads behind the
    # installation's web server.
    module Limits
      ATTEMPT = 'inclamo/sign-up/google/ip'
      VARIABLE = 'INCLAMO_SIGNUP_ADDRESS_LIMIT'
      DEFAULT = 5
      PERIOD = 1800
      # Where the page finds how many seconds are left (WebsiteSignUpController).
      WAIT = 'inclamo.sign_up.wait'

      module_function

      # Called once per process (custom/config/overlay.rb).
      def install
        return if Rack::Attack.throttles.key?(ATTEMPT)

        Rack::Attack.throttle(ATTEMPT, limit: ->(_) { WebsiteSignUp.limit(VARIABLE, DEFAULT) }, period: PERIOD) do |request|
          request.remote_ip if request.post? && request.path == START_PATH && WebsiteSignUp.open?
        end

        others = Rack::Attack.throttled_responder
        Rack::Attack.throttled_responder = lambda do |request|
          request.env['rack.attack.matched'] == ATTEMPT ? refuse(request.env) : others.call(request)
        end
      end

      def refuse(env)
        match = env['rack.attack.match_data']
        env[WAIT] = match[:period] - (match[:epoch_time] % match[:period])
        WebsiteSignUpController.action(:too_many_attempts).call(env)
      end
    end
  end
end
