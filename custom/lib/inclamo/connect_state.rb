# frozen_string_literal: true

require 'securerandom'

module Inclamo
  # The `state` of an authorization on another service's page. It is made when
  # an administrator presses Connect, travels through that service's
  # authorization page, and comes back on the callback, where it is checked
  # before the authorization code is exchanged.
  #
  #   state = "<account id>.<user id>.<nonce>.<signature>"
  #
  # - Signed: an HMAC over the account, the user and the nonce with a key
  #   derived from the installation's secret, so a state the helpdesk did not
  #   make is refused, and the account it names can be trusted. `purpose` makes
  #   the key, so a state of one service is worth nothing to another.
  # - Short-lived and single use: Redis holds it under a digest of the nonce for
  #   `lifetime`; taking it deletes it, and of two callbacks at the same instant
  #   only the one whose delete removed the key has it.
  # - Bound to the browser that pressed Connect: an HttpOnly cookie, sent back
  #   by that browser only, whose digest Redis keeps with the state. An
  #   authorization address forwarded to someone else's browser does not connect
  #   that person's account to this one.
  class ConnectState
    FORMAT = /\A(\d{1,18})\.(\d{1,18})\.([A-Za-z0-9_-]{43})\.([0-9a-f]{64})\z/

    Issued = Struct.new(:state, :browser_token, keyword_init: true)

    # outcome: :valid; :expired (past its life, used already, or from another
    # browser: the account is known, the state is not usable); :invalid (not
    # a state of this installation: nothing about it can be trusted).
    Taken = Struct.new(:outcome, :account_id, :user_id, keyword_init: true) do
      def valid?
        outcome == :valid
      end
    end

    attr_reader :cookie, :cookie_path, :lifetime

    # key: a format string with %<digest>s, the state's place in Redis.
    def initialize(purpose:, key:, cookie:, cookie_path:, lifetime: 30.minutes)
      @purpose = purpose
      @key = key
      @cookie = cookie
      @cookie_path = cookie_path
      @lifetime = lifetime
    end

    def issue(account:, user:)
      nonce = SecureRandom.urlsafe_base64(32)
      browser_token = SecureRandom.urlsafe_base64(32)
      record = { account_id: account.id, user_id: user.id, browser: digest(browser_token) }
      ::Redis::Alfred.set(key(nonce), record.to_json, ex: lifetime.to_i)
      Issued.new(state: "#{account.id}.#{user.id}.#{nonce}.#{signature(account.id, user.id, nonce)}", browser_token: browser_token)
    end

    # The cookie of an issued state, as Rails' `cookies` takes it.
    def cookie_for(issued, secure:)
      { value: issued.browser_token, path: cookie_path, httponly: true, same_site: :lax, secure: secure, expires: lifetime.from_now }
    end

    # What the callback's `state` and the browser's cookie are worth. The
    # state is used up by this call, whatever the outcome.
    def take(state, browser_token)
      match = FORMAT.match(state.to_s)
      return Taken.new(outcome: :invalid) unless match

      account_id, user_id, nonce, given = match.captures
      return Taken.new(outcome: :invalid) unless ActiveSupport::SecurityUtils.secure_compare(signature(account_id.to_i, user_id.to_i, nonce), given)

      taken = Taken.new(account_id: account_id.to_i, user_id: user_id.to_i)
      record = consume(nonce)
      return taken.tap { |one| one.outcome = :expired } unless record
      return Taken.new(outcome: :invalid) unless record['account_id'] == taken.account_id && record['user_id'] == taken.user_id

      same_browser = browser_token.present? && ActiveSupport::SecurityUtils.secure_compare(digest(browser_token), record['browser'].to_s)
      taken.tap { |one| one.outcome = same_browser ? :valid : :expired }
    end

    private

    def consume(nonce)
      raw = ::Redis::Alfred.get(key(nonce))
      return unless raw && ::Redis::Alfred.delete(key(nonce)).to_i.positive?

      JSON.parse(raw)
    rescue JSON::ParserError
      nil
    end

    def signature(account_id, user_id, nonce)
      OpenSSL::HMAC.hexdigest('SHA256', signing_key, "#{account_id}.#{user_id}.#{nonce}")
    end

    def signing_key
      Rails.application.key_generator.generate_key(@purpose, 32)
    end

    def digest(value)
      Digest::SHA256.hexdigest(value.to_s)
    end

    def key(nonce)
      format(@key, digest: digest(nonce))
    end
  end
end
