# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # The tokens of a TikTok account's authorization ("Accounts API:
      # Authentication"): the code of the authorization is exchanged once for an
      # access token of a day and a refresh token of a year. A renewed access token
      # makes the one before it worthless, and the refresh token may change with it.
      module Token
        # What TikTok gave. The expiry fields are times; `open_id` names the TikTok
        # account to this app, in every call and event.
        Grant = Struct.new(:access_token, :access_token_expires_at, :refresh_token, :refresh_token_expires_at, :open_id, :scopes, keyword_init: true) do
          # Never prints the tokens.
          def inspect
            "#<#{self.class.name} expires=#{access_token_expires_at&.iso8601}>"
          end
          alias_method :to_s, :inspect
        end

        module_function

        def exchange(auth_code, now: Time.current)
          grant(app_call('token', grant_type: 'authorization_code', auth_code: auth_code, redirect_uri: Tiktok.redirect_uri), now)
        end

        def refresh(refresh_token, now: Time.current)
          grant(app_call('refresh_token', grant_type: 'refresh_token', refresh_token: refresh_token), now)
        end

        # The app gives the authorization back: its tokens are worth nothing afterwards.
        def revoke(access_token)
          app_call('revoke', access_token: access_token)
          true
        end

        def app_call(name, **params)
          raise NotConnected, 'this installation has no app at TikTok' unless Tiktok.configured?

          Api.post("tt_user/oauth2/#{name}", json: { client_id: Tiktok.app_id, client_secret: Tiktok.app_secret, **params })
        end

        def grant(data, now)
          raise Error::InvalidResponse, 'TikTok gave no token' unless data.values_at('access_token', 'refresh_token', 'open_id').all?(&:present?)

          Grant.new(access_token: data['access_token'], access_token_expires_at: after(data['expires_in'], now),
                    refresh_token: data['refresh_token'], refresh_token_expires_at: after(data['refresh_token_expires_in'], now),
                    open_id: data['open_id'].to_s, scopes: data['scope'].to_s.split(/[,\s]+/).compact_blank)
        end

        def after(seconds, now)
          now + seconds.to_i if seconds.to_i.positive?
        end
        private_class_method :app_call, :grant, :after
      end
    end
  end
end
