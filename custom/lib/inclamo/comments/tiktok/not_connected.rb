# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # The installation has no app at TikTok, or nobody authorized it for the
      # account.
      class NotConnected < Error::NotConfigured
        def refusal
          :tiktok_not_connected
        end
      end
    end
  end
end
