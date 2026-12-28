# frozen_string_literal: true

module Inclamo
  module Provisioning
    class Claim
      # Refuses a live connection that was being opened with the earlier key of
      # live updates when Claim came between finding the user and finding the
      # account, which would be the store's by then. Asked before any stream is
      # opened; without an account nothing else is told or sent.
      #
      # Prepended to RoomChannel (custom/config/overlay.rb).
      module ChannelGuard
        private

        def ensure_stream
          return super unless @current_user.is_a?(::User) && @current_user.inclamo_claimed_since_read?

          @current_account = nil
          reject
        end
      end
    end
  end
end
