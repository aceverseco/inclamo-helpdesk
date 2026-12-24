# frozen_string_literal: true

module Inclamo
  module Comments
    class Platform
      # Comments under the posts, reels and ads of an Instagram professional
      # account linked to a Facebook Page.
      class Instagram < Platform
        # Instagram takes a like only with a permission the sign-in does not ask
        # for (Meta::Comments::PERMISSIONS), so there is none until it does.
        LIKE_PERMISSION = 'instagram_manage_engagement'
        LIKES = %i[like unlike].freeze

        def name
          INSTAGRAM
        end

        def offers?(action)
          super && (LIKES.exclude?(action.to_sym) || Meta::Comments::PERMISSIONS.include?(LIKE_PERMISSION))
        end

        # Instagram takes replies under first-level comments only: a reply to a
        # reply is posted under the comment that reply stands under.
        def reply_target(comment)
          comment.parent_external_id.presence || comment.external_id
        end

        def under_hidden?(comment)
          comment.parent_external_id.present? && comment.post.hidden_comment?(comment.parent_external_id)
        end

        # Such a reply reads as an answer to the first-level comment, so it begins
        # with the name of the person it answers, as in Instagram's own app.
        def public_text(comment, text)
          name = comment.author_name
          return text if name.blank? || reply_target(comment) == comment.external_id || text.downcase.start_with?("@#{name.downcase}")

          "@#{name} #{text}"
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

        # Until Meta grants the app Advanced Access Instagram sends no events of
        # comments, so polls bring them all: every 5 minutes then, and every 10
        # beside the events afterwards. An installation that serves every
        # account has the grant (Meta::Comments::ACCOUNTS_VARIABLE).
        def poll_every
          Comments.accounts_of(name) == :all ? 10.minutes : 5.minutes
        end

        private

        # A hidden comment takes no reply, and neither does one under it.
        def reply_refusal(comment)
          return :comment_hidden if comment.hidden?

          :first_comment_hidden if under_hidden?(comment)
        end
      end
    end
  end
end
