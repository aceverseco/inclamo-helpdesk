# frozen_string_literal: true

module Inclamo
  # Making an account on the helpdesk's own page, without a Shopify store
  # (capability website-sign-up): a person names their website, accepts the
  # operator's terms, passes a check against robots and goes on to Google, which
  # says who they are. Strangers use it, so it is closed unless the operator
  # opened it, and closed on any doubt.
  #
  #   Form        what the person filled in, and what is wrong with it;
  #   Captcha     the check against robots, asked of hCaptcha;
  #   Limits      how many attempts one network address may make;
  #   Admission   who came back from Google, and the account made for them;
  #   DailyLimit  how many accounts are made in a day.
  #
  # The way through Google is that of GoogleSignIn, and the account is made by
  # Provisioning::WebsiteAccountForProvedEmail and by nothing else.
  module WebsiteSignUp
    PAGE = '/inclamo/sign-up'
    START_PATH = '/inclamo/sign-up/google'

    SWITCH = 'INCLAMO_SIGNUP_GOOGLE'
    CAPTCHA_SITE_KEY = 'INCLAMO_SIGNUP_CAPTCHA_SITE_KEY'
    CAPTCHA_SECRET = 'INCLAMO_SIGNUP_CAPTCHA_SECRET'
    TERMS_URL = 'INCLAMO_SIGNUP_TERMS_URL'
    TERMS_VERSION = 'INCLAMO_SIGNUP_TERMS_VERSION'
    PRIVACY_URL = 'INCLAMO_SIGNUP_PRIVACY_URL'

    CAPTCHA_SCRIPT = 'https://js.hcaptcha.com/1/api.js'
    CAPTCHA_VERIFY = 'https://api.hcaptcha.com/siteverify'

    # What the operator should have proved before opening it: shown beside the
    # settings, and closing nothing.
    HEALTH_CHECKS = %i[backup restore_test].freeze

    # What the page says to a person who comes back to it, by the name its
    # address carries. A person who declined on Google's page knows why they are
    # back; after any other outcome it says to try again.
    NOTICES = { no_account: 'no-account', other_mailbox: 'other-mailbox', throw_away: 'throw-away', too_many_today: 'too-many-today',
                try_again: 'failed' }.freeze

    class << self
      # What signing up needs besides signing in with Google, by the names the
      # operator knows, and whether each is there. Read from the environment at
      # each request and never from the database.
      def settings
        { SWITCH => switched_on?, CAPTCHA_SITE_KEY => captcha_site_key.present?, CAPTCHA_SECRET => captcha_secret.present?,
          TERMS_URL => terms_url.present?, TERMS_VERSION => terms_version.present?, PRIVACY_URL => privacy_url.present? }
      end

      # While anything is missing, the page's two addresses are answered as any
      # unknown address, no page links to them and nobody makes an account.
      def open?
        settings.values.all? && GoogleSignIn.open?
      end

      # For the operator (rake inclamo:sign_in:status): what is set and what is
      # missing, never a value, and the two health checks.
      def status
        settings.map { |name, set| "#{name}: #{set ? 'set' : 'missing'}" } +
          ["Website sign-up with Google is #{open? ? 'open' : 'closed'}."] +
          HEALTH_CHECKS.map { |name| "Health check #{name}: #{Health.passes?(name) ? 'good' : 'failing'}" }
      end

      # The operator opened it and it stays closed: no page shows that, so the
      # log says it, once, when the process starts (custom/config/overlay.rb).
      def warn_when_it_stays_closed
        return unless switched_on?

        missing = GoogleSignIn.settings.merge(settings).reject { |_name, set| set }.keys
        Rails.logger.warn("[inclamo sign-up] closed, missing: #{missing.join(', ')}") if missing.any?
      end

      def captcha_site_key
        env(CAPTCHA_SITE_KEY)
      end

      def captcha_secret
        env(CAPTCHA_SECRET)
      end

      # In the end-to-end environment a stand-in the tests control may take
      # hCaptcha's place; both variables must be set.
      def captcha_script_url
        e2e_override('INCLAMO_SIGNUP_CAPTCHA_SCRIPT_URL') || CAPTCHA_SCRIPT
      end

      def captcha_verify_url
        e2e_override('INCLAMO_SIGNUP_CAPTCHA_VERIFY_URL') || CAPTCHA_VERIFY
      end

      def terms_url
        web_address(TERMS_URL)
      end

      def terms_version
        env(TERMS_VERSION)
      end

      def privacy_url
        web_address(PRIVACY_URL)
      end

      # A number the operator may set, or the one we start with.
      def limit(variable, default)
        value = Integer(ENV.fetch(variable, '').strip, 10, exception: false)
        value&.positive? ? value : default
      end

      # The page's address for a person who comes back to it after `outcome`; in
      # `language` when they had chosen one, else in their browser's.
      def page_after(outcome, language: nil)
        notice = NOTICES.fetch(outcome, NOTICES[:try_again]) unless outcome == :declined
        query = { notice: notice, lang: language }.compact
        query.empty? ? PAGE : "#{PAGE}?#{query.to_query}"
      end

      # One line for each attempt that was refused or came back from Google: the
      # outcome and, when there is a user, their number and their account's.
      # Never an email, a name or a website.
      def note(outcome, user_id: nil, account_id: nil, made: false)
        line = ["outcome: #{outcome}", ("user: #{user_id}" if user_id), ("account: #{account_id}" if account_id), ('account made' if made)]
        Rails.logger.info("[inclamo sign-up] #{line.compact.join(', ')}")
      end

      private

      def switched_on?
        env(SWITCH) == 'true'
      end

      def env(name)
        ENV.fetch(name, '').strip.presence
      end

      def e2e_override(name)
        value = env(name)
        value if value && ENV['INCLAMO_E2E'] == '1'
      end

      # An address people can open. Anything else counts as missing: the tick
      # would stand beside a link that leads nowhere.
      def web_address(name)
        value = env(name)
        uri = URI.parse(value) if value
        value if uri.is_a?(URI::HTTP) && uri.host.present?
      rescue URI::InvalidURIError
        nil
      end
    end
  end
end
