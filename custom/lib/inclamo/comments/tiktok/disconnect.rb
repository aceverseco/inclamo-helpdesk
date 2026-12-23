# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # An administrator takes the store's TikTok account out of the helpdesk
      # (capability social-comments). The tokens are erased here first, so nothing
      # more is sent with them whatever TikTok answers; then the authorization is
      # given back to TikTok. When TikTok does not take it, the owner can still end
      # it in the TikTok app.
      module Disconnect
        module_function

        def call(comment_account)
          authorization = comment_account.authorization
          return unless authorization&.live?

          token = authorization.access_token
          authorization.end!(Inclamo::CommentAuthorization::DISCONNECTED)
          Token.revoke(token)
        rescue Error => e
          Receiving.log(:warn, "the authorization of tiktok account #{comment_account.external_id} was not given back: #{e.class.name} code=#{e.code.inspect}")
        end
      end
    end
  end
end
