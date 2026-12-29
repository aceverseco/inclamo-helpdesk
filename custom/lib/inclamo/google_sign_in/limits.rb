# frozen_string_literal: true

module Inclamo
  module GoogleSignIn
    # How many attempts one network address may start, as a Rack::Attack rule
    # next to those of the provisioning (Provisioning::EntryLimits). An attempt
    # over the limit is not started: the browser goes back to the login page,
    # which says to try again. The visitor's address is the one Rails reads
    # behind the installation's web server (Rack::Attack::Request#remote_ip in
    # Chatwoot's initializer), never the web server's own.
    module Limits
      START = 'inclamo/sign-in/google/ip'
      LIMIT = 30
      PERIOD = 300

      module_function

      # Called once per process (custom/config/overlay.rb).
      def install
        return if Rack::Attack.throttles.key?(START)

        Rack::Attack.throttle(START, limit: LIMIT, period: PERIOD) do |request|
          request.remote_ip if request.get? && request.path == START_PATH && GoogleSignIn.open?
        end

        others = Rack::Attack.throttled_responder
        Rack::Attack.throttled_responder = lambda do |request|
          next others.call(request) unless request.env['rack.attack.matched'] == START

          [302, { 'location' => GoogleSignIn.login_page(:failed), 'cache-control' => 'no-store' }, []]
        end
      end
    end
  end
end
