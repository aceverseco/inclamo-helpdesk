# frozen_string_literal: true

require 'securerandom'

module Inclamo
  module Marketplaces
    # The `state` of a sign-in at a platform (capability olx-connection). It is
    # made when an administrator starts connecting, travels through the
    # platform's sign-in page and comes back on the return address, where it is
    # checked before the platform's code is exchanged.
    #
    #   state = "<account id>.<user id>.<nonce>.<signature>"
    #
    # - Signed with a key derived from the installation's secret: a state the
    #   helpdesk did not make is refused, and the account it names can be trusted.
    # - Short-lived and used once: Redis holds it under a digest of the nonce for
    #   LIFETIME; taking it deletes it, and of two returns at the same instant
    #   only the one whose delete removed the key has it.
    # - Bound to the browser that started, by an HttpOnly cookie whose digest
    #   Redis keeps: an address passed on to somebody else connects nothing.
    # - Redis also keeps what the sign-in is for: the platform, the country, and
    #   the connection when a shop signs in again.
    module AuthorizationState
      LIFETIME = 30.minutes
      KEY = 'INCLAMO_MARKETPLACES_STATE::%<digest>s'
      COOKIE = 'inclamo_marketplaces_sign_in'
      FORMAT = /\A(\d{1,18})\.(\d{1,18})\.([A-Za-z0-9_-]{43})\.([0-9a-f]{64})\z/

      Issued = Data.define(:state, :browser_token) do
        # Never prints either of them.
        def inspect
          "#<#{self.class.name}>"
        end
        alias_method :to_s, :inspect
      end

      # outcome: :valid; :expired (past its life, used already, of another
      # platform or from another browser: the account is known, the state is not
      # usable); :invalid (not a state of this installation: nothing about it can
      # be trusted).
      Taken = Data.define(:outcome, :account_id, :user_id, :country, :connection_id) do
        def initialize(outcome:, account_id: nil, user_id: nil, country: nil, connection_id: nil) = super

        def valid?
          outcome == :valid
        end
      end

      module_function

      def issue(account:, user:, platform:, country:, connection: nil)
        nonce = SecureRandom.urlsafe_base64(32)
        browser_token = SecureRandom.urlsafe_base64(32)
        record = { account_id: account.id, user_id: user.id, browser: digest(browser_token),
                   platform: platform.to_s, country: country, connection_id: connection&.id }
        ::Redis::Alfred.set(key(nonce), record.to_json, ex: LIFETIME.to_i)
        Issued.new(state: "#{account.id}.#{user.id}.#{nonce}.#{signature(account.id, user.id, nonce)}", browser_token: browser_token)
      end

      # What the `state` that came back from `platform` and the browser's cookie
      # are worth. The state is used up by this call, whatever the outcome.
      def take(state, browser_token, platform:)
        account_id, user_id, nonce, given = FORMAT.match(state.to_s)&.captures
        return Taken.new(outcome: :invalid) unless given && same?(signature(account_id.to_i, user_id.to_i, nonce), given)

        record = consume(nonce)
        good = record && record['platform'] == platform.to_s && same?(digest(browser_token), record['browser'])
        whose = { account_id: account_id.to_i, user_id: user_id.to_i }
        return Taken.new(outcome: :expired, **whose) unless good

        Taken.new(outcome: :valid, country: record['country'], connection_id: record['connection_id'], **whose)
      end

      # The only address the browser gives its cookie to.
      def cookie_path(platform)
        format(RETURN_PATH, platform: platform)
      end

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
        Rails.application.key_generator.generate_key('inclamo marketplaces sign-in state', 32)
      end

      def digest(value)
        Digest::SHA256.hexdigest(value.to_s)
      end

      def same?(one, other)
        ActiveSupport::SecurityUtils.secure_compare(one, other.to_s)
      end

      def key(nonce)
        format(KEY, digest: digest(nonce))
      end
      private_class_method :consume, :signature, :signing_key, :digest, :same?, :key
    end
  end
end
