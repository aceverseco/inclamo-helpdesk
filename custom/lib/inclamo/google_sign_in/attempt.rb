# frozen_string_literal: true

module Inclamo
  module GoogleSignIn
    # One attempt to come in with Google, from the page that offers it to the
    # answer Google sends back:
    #   - its `state`, 256 random bits, travels through Google's page and says
    #     nothing. Redis holds, under a digest of it, what the attempt is for
    #     and what the page that started it wants back, for LIFETIME. Taking it
    #     deletes it, and of two answers at the same instant only the one whose
    #     delete removed the key has it;
    #   - it belongs to the browser that started it: an HttpOnly cookie, sent
    #     back by that browser only, whose digest is kept with it. An answer
    #     opened in another browser signs nobody in there;
    #   - its `nonce` comes back inside Google's identity token, so a token made
    #     for another attempt is not taken (Identity).
    module Attempt
      # What an attempt may be for: coming in from the login page, or making an
      # account on the sign-up page (WebsiteSignUp).
      SIGN_IN = 'sign_in'
      SIGN_UP = 'sign_up'

      LIFETIME = 15.minutes
      KEY = 'INCLAMO_GOOGLE_ATTEMPT::%<digest>s'
      COOKIE = 'inclamo_google_attempt'
      STATE = /\A[A-Za-z0-9_-]{43}\z/

      Issued = Struct.new(:state, :nonce, :browser_token, keyword_init: true)

      # outcome: :valid; :attempt_unknown (never started here, used already or
      # past its life); :other_browser. `carried` is what the starting page
      # gave, with string keys.
      Taken = Struct.new(:outcome, :purpose, :carried, :nonce_digest, keyword_init: true) do
        def valid?
          outcome == :valid
        end

        def nonce?(value)
          value.is_a?(String) && ActiveSupport::SecurityUtils.secure_compare(Attempt.digest(value), nonce_digest.to_s)
        end
      end

      module_function

      def issue(purpose:, carried: {})
        issued = Issued.new(state: SecureRandom.urlsafe_base64(32), nonce: SecureRandom.urlsafe_base64(32),
                            browser_token: SecureRandom.urlsafe_base64(32))
        record = { purpose: purpose, carried: carried, nonce: digest(issued.nonce), browser: digest(issued.browser_token) }
        ::Redis::Alfred.set(key(issued.state), record.to_json, ex: LIFETIME.to_i)
        issued
      end

      # The attempt an answer belongs to, used up by this call whatever the
      # outcome.
      def take(state, browser_token)
        record = consume(state)
        return Taken.new(outcome: :attempt_unknown) unless record

        same_browser = browser_token.present? && ActiveSupport::SecurityUtils.secure_compare(digest(browser_token), record['browser'].to_s)
        Taken.new(outcome: same_browser ? :valid : :other_browser, purpose: record['purpose'], carried: record['carried'],
                  nonce_digest: record['nonce'])
      end

      # The cookie of the browser that started the attempt. Google's answer is
      # a link followed from another site, which `lax` lets through.
      def cookie(issued, request)
        { value: issued.browser_token, path: CALLBACK_PATH, httponly: true, same_site: :lax, secure: request.ssl?, expires: LIFETIME.from_now }
      end

      # The cookie's name for an attempt to sign up. A person may have the
      # sign-up page open in two tabs, and both end in their one account, so
      # each attempt has a cookie of its own. The login page's button has COOKIE
      # for all of its presses: a later one takes the place of the one before.
      def own_cookie(state)
        "#{COOKIE}_#{digest(state).first(16)}"
      end

      def digest(value)
        Digest::SHA256.hexdigest(value.to_s)
      end

      def consume(state)
        return unless state.is_a?(String) && STATE.match?(state)

        raw = ::Redis::Alfred.get(key(state))
        JSON.parse(raw) if raw && ::Redis::Alfred.delete(key(state)).to_i.positive?
      end

      def key(state)
        format(KEY, digest: digest(state))
      end
      private_class_method :consume, :key
    end
  end
end
