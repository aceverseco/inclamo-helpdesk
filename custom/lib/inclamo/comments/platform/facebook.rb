# frozen_string_literal: true

module Inclamo
  module Comments
    class Platform
      # Comments under a Facebook Page's posts and ads.
      class Facebook < Platform
        def name
          FACEBOOK
        end

        # A message's text holds at most 2,000 characters (Send API).
        def private_text_limit
          2_000
        end

        def private_text_length(text)
          text.length
        end

        # What the limit counts, for the screen.
        def private_text_unit
          'characters'
        end

        # How often the polls read an account beside its events.
        def poll_every
          10.minutes
        end
      end
    end
  end
end
