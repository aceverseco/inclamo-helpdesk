# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # TikTok's list does not hold the comment that was asked for by its id. The
      # list may be behind an event, so this alone does not say that it is gone.
      class NotListed < Error::InvalidResponse; end
    end
  end
end
