# frozen_string_literal: true

module Inclamo
  module Comments
    class Platform
      # Comments under a TikTok account's own videos and photo posts. TikTok has no
      # private message for them here: it takes one only through its messages, which
      # are another connection.
      class Tiktok < Platform
        # "Length limit: 1,200 characters" (Reply to an existing comment).
        REPLY_LIMIT = 1_200

        def name
          TIKTOK
        end

        def offers?(action)
          super && action.to_sym != :private_message
        end

        # TikTok deletes only what the account wrote itself; a commenter's comment
        # can be hidden.
        def refusal(action, comment, now: Time.current)
          return super unless action.to_sym == :delete && !comment.own?

          comment.deleted_on_platform? ? :comment_deleted : :tiktok_delete_own_only
        end

        def not_connected
          :tiktok_not_connected
        end

        # TikTok does not say what it counts as a character, so an emoji counts as
        # two, the most it can be.
        def reply_text_refusal(text)
          :tiktok_reply_too_long if text.encode('UTF-16LE').bytesize / 2 > REPLY_LIMIT
        end

        # Replies stand under first-level comments. TikTok says which comment a reply
        # answers, which may be a reply too: then the one that stands above both.
        def reply_target(comment)
          above = comment.parent_external_id.presence
          return comment.external_id unless above

          Inclamo::Comment.known(TIKTOK, above)&.parent_external_id.presence || above
        end

        # Beside TikTok's events, which come within five minutes and may not come at all.
        def poll_every
          10.minutes
        end

        # There is no private message to write.
        def private_text_limit
          0
        end

        def private_text_length(text)
          text.length
        end

        def private_text_unit
          'characters'
        end

        def private_button?
          false
        end

        private

        # TikTok's pages do not say what becomes of a reply to a comment nobody sees.
        def reply_refusal(comment)
          :tiktok_comment_hidden if comment.hidden?
        end
      end
    end
  end
end
