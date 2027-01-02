# frozen_string_literal: true

module Inclamo
  # Making an account on the helpdesk's own page, without a Shopify store
  # (capability website-sign-up): a person names their website, accepts the
  # operator's terms and passes a check against robots. Then they prove an
  # e-mail in one of two ways: they go on to Google, which says who they are, or
  # they name an e-mail and open the link in a letter sent there. Strangers use
  # it, so each way is closed unless the operator opened it, and closed on any
  # doubt.
  #
  #   Form          what the person filled in, and what is wrong with it;
  #   Captcha       the check against robots, asked of hCaptcha;
  #   Limits        how many attempts, and passwords, one visitor may send;
  #   DailyLimit    how many accounts are made in a day;
  #   Admission     who came back from Google, and the account made for them.
  #
  # By a letter:
  #   Registration  what the person gave, kept until the link is used;
  #   LetterJob     which letter they get, and what happens when it does not go;
  #   LetterLimit   how many letters one mailbox gets;
  #   DailyLetters  how many letters are asked for in a day;
  #   Mailer        the three letters;
  #   Confirmation  the account made once the link was opened and its page sent.
  #
  # The way through Google is that of GoogleSignIn, and the account is made by
  # Provisioning::WebsiteAccountForProvedEmail and by nothing else.
  module WebsiteSignUp
    PAGE = '/inclamo/sign-up'
    START_PATH = '/inclamo/sign-up/google'
    EMAIL_PATH = '/inclamo/sign-up/email'
    # A letter's link has its secret after it; InclamoSecretPath takes it out.
    CONFIRM_PATH = '/inclamo/sign-up/confirm'
    # The first page of an account made on the page, inside the account.
    SETUP = 'settings/setup'

    SWITCH = 'INCLAMO_SIGNUP_GOOGLE'
    EMAIL_SWITCH = 'INCLAMO_SIGNUP_EMAIL'
    CAPTCHA_SITE_KEY = 'INCLAMO_SIGNUP_CAPTCHA_SITE_KEY'
    CAPTCHA_SECRET = 'INCLAMO_SIGNUP_CAPTCHA_SECRET'
    TERMS_URL = 'INCLAMO_SIGNUP_TERMS_URL'
    TERMS_VERSION = 'INCLAMO_SIGNUP_TERMS_VERSION'
    PRIVACY_URL = 'INCLAMO_SIGNUP_PRIVACY_URL'
    # What the page says an account gets of the AI for free in a month. The
    # operator's promise, and nothing here counts or limits by it.
    AI_TICKETS = 'INCLAMO_SIGNUP_AI_TICKETS'
    AI_VOICE_MINUTES = 'INCLAMO_SIGNUP_AI_VOICE_MINUTES'
    # Chatwoot's own, for all of the installation's mail. Without them it would
    # go out from Chatwoot's address, and through no server anybody set.
    MAIL_SERVER = 'SMTP_ADDRESS'
    SENDER = 'MAILER_SENDER_EMAIL'

    CAPTCHA_SCRIPT = 'https://js.hcaptcha.com/1/api.js'
    CAPTCHA_VERIFY = 'https://api.hcaptcha.com/siteverify'

    # What the operator should have proved before opening it: shown beside the
    # settings, and closing nothing.
    HEALTH_CHECKS = %i[backup restore_test].freeze
    # So is Chatwoot's setting without which no answer in a chat goes by e-mail.
    DOMAIN = 'MAILER_INBOUND_EMAIL_DOMAIN'

    # What the page says to a person who comes back to it, by the name its
    # address carries. A person who declined on Google's page knows why they are
    # back; after any other outcome it says to try again.
    NOTICES = { no_account: 'no-account', other_mailbox: 'other-mailbox', throw_away: 'throw-away', too_many_today: 'too-many-today',
                link_too_old: 'old-link', try_again: 'failed' }.freeze

    class << self
      # What signing up with Google needs besides signing in with Google, by the
      # names the operator knows, and whether each is there. Read from the
      # environment at each request and never from the database.
      def settings
        { SWITCH => switched_on?(SWITCH) }.merge(shared_settings)
      end

      # What signing up by e-mail needs besides what both ways do: its own
      # switch, a mail server and a sender.
      def email_settings
        { EMAIL_SWITCH => switched_on?(EMAIL_SWITCH), MAIL_SERVER => env(MAIL_SERVER).present?, SENDER => sender.present? }
      end

      # While a way is closed its addresses are answered as any unknown address
      # and the page does not offer it; while both are, there is no page and no
      # other links to it. Nobody makes an account by a closed way.
      def open?
        google_open? || email_open?
      end

      def google_open?
        settings.values.all? && GoogleSignIn.open?
      end

      # Without the Google client: it needs the hosted mark and the request
      # limits of GoogleSignIn, and nothing else of it.
      def email_open?
        all_for_email.values.all?
      end

      # For the operator (rake inclamo:sign_in:status): what is set and what is
      # missing, never a value, and what closes nothing.
      def status
        lines_of(settings) + ["Website sign-up with Google is #{google_open? ? 'open' : 'closed'}."] +
          lines_of(email_settings) + ["Website sign-up by e-mail is #{email_open? ? 'open' : 'closed'}."] +
          HEALTH_CHECKS.map { |name| "Health check #{name}: #{Health.passes?(name) ? 'good' : 'failing'}" } +
          lines_of({ DOMAIN => Account.new.inbound_email_domain.present? }, 'missing, so answers in the chat are not sent by e-mail') +
          lines_of(ai_settings, 'missing, so the page does not say what the free AI gives')
      end

      # The operator opened a way and it stays closed: no page shows that, so
      # the log says it, once, when the process starts (custom/config/overlay.rb).
      def warn_when_it_stays_closed
        warn_of_missing('closed', GoogleSignIn.settings.merge(settings)) if switched_on?(SWITCH)
        warn_of_missing('by e-mail closed', all_for_email) if switched_on?(EMAIL_SWITCH)
      end

      # Nor does a page show that a number about the AI was set and is not said,
      # since the other one is missing or it is no number above zero.
      def warn_of_half_an_allowance
        warn_of_missing('the page does not say what the free AI gives', ai_settings) if ai_settings.keys.any? { |name| env(name) }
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

      # Each in `language` when the operator named an address of its own for it
      # (INCLAMO_SIGNUP_TERMS_URL_UK), else the one address there is.
      def terms_url(language = nil)
        address_in(language, TERMS_URL)
      end

      def terms_version
        env(TERMS_VERSION)
      end

      def privacy_url(language = nil)
        address_in(language, PRIVACY_URL)
      end

      # What an account gets of the AI for free in a month: the conversations it
      # answers and the minutes it speaks in the chat on the website. Nil without
      # both numbers: half of it would read as all there is.
      def ai_allowance
        { tickets: limit(AI_TICKETS, nil), voice_minutes: limit(AI_VOICE_MINUTES, nil) } if ai_settings.values.all?
      end

      # Who the letters come from, as the operator wrote it: an address, or a
      # name with one. Anything else counts as missing.
      def sender
        value = env(SENDER)
        value if value && Mail::Address.new(value).domain.present?
      rescue Mail::Field::ParseError
        nil
      end

      # Whether mail can leave the installation at all, by its settings: nothing is
      # sent and no server is asked. Where Chatwoot is developed, letters are opened
      # in the browser.
      def mail?
        Rails.env.development? || (env(MAIL_SERVER).present? && sender.present?)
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

      # Where a person comes in once they are signed in. An account made for them
      # just now opens on its setup, which gives the chat's code for their
      # website and says what else is left (capability account-without-store);
      # any other opens on its dashboard.
      def first_page(account_id, made:)
        "/app/accounts/#{account_id}/#{made ? SETUP : 'dashboard'}"
      end

      # The login page for whoever has to sign in on the way there, in the
      # language they signed up in. `made` is the number of the account made for
      # them just now, which then opens on that same first page.
      def login_page(word = nil, language:, made: nil)
        GoogleSignIn.login_page(word, language: language, account_id: made, page: (SETUP if made))
      end

      # One line for each attempt that was refused, came back from Google or
      # asked for a letter, and for what became of the letter and of its link:
      # the outcome and, when there is a user, their number and their account's.
      # Never an email, a name, a website or a link.
      def note(outcome, user_id: nil, account_id: nil, made: false)
        line = ["outcome: #{outcome}", ("user: #{user_id}" if user_id), ("account: #{account_id}" if account_id), ('account made' if made)]
        Rails.logger.info("[inclamo sign-up] #{line.compact.join(', ')}")
      end

      # What kept an account from being made, beside the attempt's one line: the
      # class only, since the database's message may hold the email.
      def note_failure(error)
        Rails.logger.error("[inclamo] website account not made: #{error.class}")
      end

      private

      def shared_settings
        { CAPTCHA_SITE_KEY => captcha_site_key.present?, CAPTCHA_SECRET => captcha_secret.present?,
          TERMS_URL => terms_url.present?, TERMS_VERSION => terms_version.present?, PRIVACY_URL => privacy_url.present? }
      end

      def ai_settings
        [AI_TICKETS, AI_VOICE_MINUTES].index_with { |name| limit(name, nil).present? }
      end

      def all_for_email
        GoogleSignIn.settings.except(*GoogleSignIn::CLIENT).merge(shared_settings, email_settings)
      end

      def lines_of(settings, otherwise = 'missing')
        settings.map { |name, set| "#{name}: #{set ? 'set' : otherwise}" }
      end

      def warn_of_missing(what, settings)
        missing = settings.reject { |_name, set| set }.keys
        Rails.logger.warn("[inclamo sign-up] #{what}, missing: #{missing.join(', ')}") if missing.any?
      end

      def switched_on?(name)
        env(name) == 'true'
      end

      def env(name)
        ENV.fetch(name, '').strip.presence
      end

      def e2e_override(name)
        value = env(name)
        value if value && ENV['INCLAMO_E2E'] == '1'
      end

      # The address of one language never stands alone: without the setting for
      # all of them sign-up is closed, and that one is what the status names.
      def address_in(language, name)
        general = web_address(name)
        (web_address("#{name}_#{language.to_s.upcase}") if general && Language::ALL.include?(language.to_s)) || general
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
