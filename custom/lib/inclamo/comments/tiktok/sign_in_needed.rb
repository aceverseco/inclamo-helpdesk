# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # TikTok no longer takes the account's authorization.
      class SignInNeeded < Error::Unauthorized
        def refusal
          :tiktok_sign_in
        end
      end
    end
  end
end
