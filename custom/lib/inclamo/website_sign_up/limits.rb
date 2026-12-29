# frozen_string_literal: true

module Inclamo
  module WebsiteSignUp
    # What one visitor may send to the sign-up pages, as Rack::Attack rules next
    # to that of signing in with Google (GoogleSignIn::Limits), which stays as it
    # is:
    #   ATTEMPT  attempts to sign up, with Google and by e-mail together. One
    #            over the limit reaches neither the captcha nor Google, and no
    #            letter is sent;
    #   CONFIRM  passwords sent from the page of a letter, a count of its own.
    #            Each may cost a few hashes, and a link that is not used up lets
    #            its owner send as many as they like. One over the limit is not
    #            looked at, and the link stays.
    # The page is shown again either way and says when to come back.
    module Limits
      ATTEMPT = 'inclamo/sign-up/ip'
      VARIABLE = 'INCLAMO_SIGNUP_ADDRESS_LIMIT'
      DEFAULT = 5
      PERIOD = 1800

      # More than a person needs whose passwords are refused, one after another.
      CONFIRM = 'inclamo/sign-up/confirm/ip'
      CONFIRM_LIMIT = 20
      CONFIRM_PERIOD = 300

      # Where the page finds how many seconds are left (WebsiteSignUpController,
      # WebsiteSignUpConfirmationController).
      WAIT = 'inclamo.sign_up.wait'
      # The bits of an IPv6 address that name the network of one visitor.
      NETWORK = 64

      module_function

      # Called once per process (custom/config/overlay.rb).
      def install
        return if Rack::Attack.throttles.key?(ATTEMPT)

        Rack::Attack.throttle(ATTEMPT, limit: ->(_) { WebsiteSignUp.limit(VARIABLE, DEFAULT) }, period: PERIOD) do |request|
          visitor(request) if request.post? && attempt?(request.path)
        end
        Rack::Attack.throttle(CONFIRM, limit: CONFIRM_LIMIT, period: CONFIRM_PERIOD) do |request|
          visitor(request) if request.post? && password?(request.path)
        end

        others = Rack::Attack.throttled_responder
        Rack::Attack.throttled_responder = lambda do |request|
          page = page_of(request.env['rack.attack.matched'])
          page ? refuse(request.env, page) : others.call(request)
        end
      end

      # At a way that is open; a closed one is an unknown address.
      def attempt?(path)
        case path
        when START_PATH then WebsiteSignUp.google_open?
        when EMAIL_PATH then WebsiteSignUp.email_open?
        end
      end

      def password?(path)
        path == CONFIRM_PATH && WebsiteSignUp.email_open?
      end

      # Whom a request counts for: the address Rails reads behind the
      # installation's web server, and of an IPv6 one its network, since a
      # visitor has all the addresses of that and may use another each time.
      def visitor(request)
        address = IPAddr.new(request.remote_ip).native
        (address.ipv6? ? address.mask(NETWORK) : address).to_s
      rescue IPAddr::Error
        request.remote_ip
      end

      def page_of(rule)
        case rule
        when ATTEMPT then WebsiteSignUpController
        when CONFIRM then WebsiteSignUpConfirmationController
        end
      end

      def refuse(env, page)
        match = env['rack.attack.match_data']
        env[WAIT] = match[:period] - (match[:epoch_time] % match[:period])
        page.action(:too_many_attempts).call(env)
      end
    end
  end
end
