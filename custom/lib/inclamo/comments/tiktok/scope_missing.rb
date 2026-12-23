# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # The authorization does not include what the call needs, or the app does not.
      class ScopeMissing < Error::PermissionMissing
        def refusal
          :tiktok_permission_missing
        end
      end
    end
  end
end
