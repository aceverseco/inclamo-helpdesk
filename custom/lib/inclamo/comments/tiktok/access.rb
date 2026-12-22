# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # The access token of one account's authorization, as a call needs it. TikTok
      # refuses a token once a newer one was given or the owner took the
      # authorization back. Nothing was done then, so the call is made again, once,
      # with the token in use now, renewed first when it is the refused one.
      class Access
        def initialize(authorization)
          @authorization = authorization
          @token = authorization.access_token
        end

        # Yields the token; answers what the block does.
        def with_token
          raise NotConnected, 'nobody authorized the app for the TikTok account' if @token.blank?

          yield @token
        rescue SignInNeeded
          @token = TokenRenewal.replacement(@authorization, refused: @token)
          raise if @token.blank?

          yield @token
        end
      end
    end
  end
end
