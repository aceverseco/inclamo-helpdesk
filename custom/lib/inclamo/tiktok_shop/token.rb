# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # TikTok Shop's authorization server (Authorization overview, "Get Access
    # Token API" and "Get Refresh Token API"): the code of the seller's
    # authorization is exchanged once for an access token and a refresh token,
    # and the refresh token gives a new access token before the old one
    # expires (seven days by default). Both are GET requests with the app key
    # and secret in the query, as TikTok asks; the address is never logged,
    # no error repeats it, and Http keeps it from instrumentation that would
    # record the query (Sentry's spans).
    module Token
      DEFAULT_TIME_LIMIT = 10 # seconds

      # What the authorization server answered. The expiry fields are times.
      Grant = Struct.new(:access_token, :access_token_expires_at, :refresh_token, :refresh_token_expires_at,
                         :open_id, :seller_name, :seller_base_region, :user_type, :granted_scopes, keyword_init: true) do
        # A seller's authorization (TikTok's user_type 0); creators and
        # partners authorize other kinds of apps.
        def seller?
          user_type.to_i.zero?
        end

        # Never prints the tokens.
        def inspect
          "#<#{self.class.name} seller_base_region=#{seller_base_region.inspect} expires=#{access_token_expires_at&.iso8601}>"
        end
        alias_method :to_s, :inspect
      end

      module_function

      # The authorization code of the callback. TikTok's grant type for it is
      # `authorized_code`, not OAuth's `authorization_code`.
      def exchange(auth_code, **)
        raise ArgumentError, 'an authorization code is required' if auth_code.blank?

        call('/api/v2/token/get', { auth_code: auth_code.to_s, grant_type: 'authorized_code' }, **)
      end

      def refresh(refresh_token, **)
        raise ArgumentError, 'a refresh token is required' if refresh_token.blank?

        call('/api/v2/token/refresh', { refresh_token: refresh_token.to_s, grant_type: 'refresh_token' }, **)
      end

      def call(path, params, app_key: TiktokShop.app_key, app_secret: TiktokShop.app_secret, base_url: TiktokShop.auth_base_url,
               time_limit: DEFAULT_TIME_LIMIT, now: Time.current)
        raise Error::NotConfigured, 'TikTok Shop is not configured on this installation' if app_key.blank? || app_secret.blank?

        query = URI.encode_www_form({ app_key: app_key, app_secret: app_secret }.merge(params))
        uri = URI.parse("#{base_url}#{path}?#{query}")
        data = Client.data_of(Http.request(:get, uri, headers: { 'accept' => 'application/json' }, time_limit: time_limit))
        grant(data, now)
      end

      def grant(data, now)
        raise Error::InvalidResponse, 'TikTok Shop gave no token' if data['access_token'].blank? || data['refresh_token'].blank?

        Grant.new(access_token: data['access_token'], access_token_expires_at: expiry(data['access_token_expire_in'], now),
                  refresh_token: data['refresh_token'], refresh_token_expires_at: expiry(data['refresh_token_expire_in'], now),
                  open_id: data['open_id'], seller_name: data['seller_name'], seller_base_region: data['seller_base_region'],
                  user_type: data['user_type'], granted_scopes: Array(data['granted_scopes']).map(&:to_s))
      end

      # TikTok documents the `*_expire_in` fields as Unix timestamps. A small
      # number would be a count of seconds instead; it is read as such rather
      # than as a time in 1970.
      def expiry(value, now)
        seconds = value.to_i
        return nil unless seconds.positive?

        seconds > 1_000_000_000 ? Time.zone.at(seconds) : now + seconds
      end
    end
  end
end
