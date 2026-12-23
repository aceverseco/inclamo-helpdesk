# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # The calls TikTok takes now are used up, by our own count: this one was not
      # made, and may be made in `wait` seconds.
      class Later < Error::Throttled
        attr_reader :wait

        def initialize(message = 'the calls TikTok takes now are used up', wait:)
          super(message)
          @wait = wait
        end
      end
    end
  end
end
