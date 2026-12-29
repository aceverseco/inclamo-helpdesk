# frozen_string_literal: true

module Inclamo
  module Provisioning
    class Claim
      # An API key and its user are read one after the other. Claim may come
      # between: the key was good, and the user is read as Claim left them and
      # remembers nothing (Holder). So the key is asked about once more after
      # its user was read: still there, the user was read before Claim.
      #
      # Prepended to AccessTokenAuthHelper (custom/config/overlay.rb).
      module KeyGuard
        def authenticate_access_token!
          super
          return if performed? || !@resource.is_a?(::User)

          good = ::AccessToken.uncached { ::AccessToken.exists?(id: @access_token.id, token: @access_token.token) }
          render_unauthorized('Invalid Access Token') unless good
        end
      end
    end
  end
end
