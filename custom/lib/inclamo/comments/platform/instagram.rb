# frozen_string_literal: true

module Inclamo
  module Comments
    class Platform
      # Comments under the posts, reels and ads of an Instagram professional
      # account linked to a Facebook Page.
      class Instagram < Platform
        # More than 50 likes in 5 seconds lock the action for an hour (IG User likes).
        LIKES_AT_ONCE = 50
        LIKES_SPAN = 5.seconds

        def name
          INSTAGRAM
        end

        # Instagram takes replies under first-level comments only: a reply to a
        # reply is posted under the comment that reply stands under.
        def reply_target(comment)
          comment.parent_external_id.presence || comment.external_id
        end

        # A message's text holds at most 1,000 bytes of UTF-8 (Instagram's Send API).
        def private_text_limit
          1_000
        end

        def private_text_length(text)
          text.bytesize
        end

        # What the limit counts, for the screen.
        def private_text_unit
          'bytes'
        end

        def private_button?
          false
        end

        # Until Meta grants the app Advanced Access Instagram sends no events of
        # comments, so polls bring them all: every 5 minutes then, and every 10
        # beside the events afterwards. An installation that serves every
        # account has the grant (Comments::TRIAL_ACCOUNTS_VARIABLE).
        def poll_every
          Comments.trial_accounts == :all ? 10.minutes : 5.minutes
        end

        private

        # A hidden comment takes no reply.
        def reply_refusal(comment)
          :comment_hidden if comment.hidden?
        end
      end
    end
  end
end
