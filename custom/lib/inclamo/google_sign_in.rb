# frozen_string_literal: true

module Inclamo
  # "Sign in with Google" on the login page of a hosted helpdesk (capability
  # google-sign-in): a person who is a user of an account already comes in with
  # Google in place of a password. Google is asked who the person is, through a
  # client of the operator's own, and for nothing else. Chatwoot's variable for
  # Google stays empty: it would also offer to connect a whole Google mailbox.
  #
  #   Attempt    one way to Google and back, for one browser, usable once;
  #   Exchange   the authorization code for Google's identity token;
  #   Identity   who Google says the person is, once the token was checked;
  #   Admission  who that is here, and whether they come in;
  #   Limits     how many attempts one network address may start.
  module GoogleSignIn
    START_PATH = '/inclamo/sign-in/google'
    CALLBACK_PATH = '/inclamo/google/callback'

    AUTHORIZE_URL = 'https://accounts.google.com/o/oauth2/v2/auth'
    TOKEN_URL = 'https://oauth2.googleapis.com/token'
    # The person's identity, email and name: no mailbox, no contacts.
    SCOPE = 'openid email profile'

    CLIENT = %w[INCLAMO_GOOGLE_CLIENT_ID INCLAMO_GOOGLE_CLIENT_SECRET].freeze

    LOGIN_PAGE = '/app/login'
    # What the login page says to a person who comes back to it, by the name
    # its address carries (dashboard/inclamo/googleSignIn.js has the texts).
    # `account_ready` is the sign-up's (websiteSignUp.js beside it): the account is
    # made, and the person signs in with the password they have.
    LOGIN_ERRORS = { no_account: 'google-no-account', other_mailbox: 'google-other-mailbox', failed: 'google-failed',
                     account_ready: 'account-ready' }.freeze

    # Google's answer signs nobody in. `outcome` is why, in the words of the
    # log line: never anything the answer held.
    class Refused < StandardError
      attr_reader :outcome

      def initialize(outcome)
        @outcome = outcome
        super(outcome.to_s)
      end
    end

    class << self
      # What this way in needs, by the names the operator knows, and whether
      # each is there: the hosted mark, the client's two values, and request
      # limits that are on. Read anew at each request.
      def settings
        { 'INCLAMO_APP_PROVISIONING_SECRET' => Provisioning.enabled? }
          .merge(CLIENT.index_with { |name| env(name).present? })
          .merge('ENABLE_RACK_ATTACK' => Rack::Attack.enabled.present?)
      end

      # Whether the login page offers Google. While anything is missing the page
      # is as it was and both addresses answer like any unknown address.
      def open?
        settings.values.all?
      end

      # For the operator (rake inclamo:sign_in:status): what is set and what is
      # missing, never a value.
      def status
        settings.map { |name, set| "#{name}: #{set ? 'set' : 'missing'}" } << "Sign-in with Google is #{open? ? 'open' : 'closed'}."
      end

      # A client with one of its two values is a mistake no page shows, so the
      # log says it, once, when the process starts (custom/config/overlay.rb).
      def warn_of_half_a_client
        missing = CLIENT.reject { |name| env(name) }
        Rails.logger.warn("[inclamo google sign-in] closed: #{missing.first} is missing") if missing.one?
      end

      def client_id
        env('INCLAMO_GOOGLE_CLIENT_ID')
      end

      def client_secret
        env('INCLAMO_GOOGLE_CLIENT_SECRET')
      end

      # The login page, in `language` for a person who came from a page in one.
      # Once they are signed in, a second factor included, it opens the account
      # `account_id` on `page`, such as WebsiteSignUp::SETUP.
      def login_page(error = nil, language: nil, account_id: nil, page: nil)
        query = { error: error && LOGIN_ERRORS.fetch(error), locale: language, sso_account_id: account_id, redirect_url: page }.compact
        query.empty? ? LOGIN_PAGE : "#{LOGIN_PAGE}?#{query.to_query}"
      end

      # Where Google sends the person back to. The client has to name it among
      # its redirect addresses.
      def redirect_uri
        "#{Provisioning.helpdesk_url}#{CALLBACK_PATH}"
      end

      # Google's page for one attempt. The person chooses the account there
      # each time, also when the browser is signed in to one.
      def authorize_url(attempt)
        query = { client_id: client_id, redirect_uri: redirect_uri, response_type: 'code', scope: SCOPE,
                  state: attempt.state, nonce: attempt.nonce, prompt: 'select_account' }
        "#{e2e_override('INCLAMO_GOOGLE_AUTHORIZE_URL') || AUTHORIZE_URL}?#{URI.encode_www_form(query)}"
      end

      # In the end-to-end environment a stand-in the tests control may take
      # Google's place; both variables must be set.
      def token_url
        e2e_override('INCLAMO_GOOGLE_TOKEN_URL') || TOKEN_URL
      end

      private

      def env(name)
        ENV.fetch(name, '').strip.presence
      end

      def e2e_override(name)
        value = env(name)
        value if value && ENV['INCLAMO_E2E'] == '1'
      end
    end
  end
end
