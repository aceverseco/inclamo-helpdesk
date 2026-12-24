# frozen_string_literal: true

module Inclamo
  module Comments
    class Platform
      # Comments under a TikTok account's own videos and photo posts. TikTok has no
      # private message for them here: it takes one only through its messages, which
      # are another connection.
      class Tiktok < Platform
        # "Length limit: 1,200 characters (UTF-8 encoding)" (Reply to an existing
        # comment).
        REPLY_LIMIT = 1_200
        # More answers to answers than a thread has: a circle of parents ends here.
        LEVELS = 100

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

        # TikTok's words leave open what it counts as a character, so an emoji counts
        # as two. Should TikTok count bytes, it refuses a shorter text than this, and
        # its own words are shown with the refusal.
        def reply_text_refusal(text)
          :tiktok_reply_too_long if reply_text_length(text) > reply_text_limit
        end

        def reply_text_limit
          REPLY_LIMIT
        end

        def reply_text_length(text)
          text.encode('UTF-16LE').bytesize / 2
        end

        def reply_text_unit
          'utf16'
        end

        # Replies stand under first-level comments. TikTok says which comment a reply
        # answers, which may be a reply too, and that one's as well: so the one above
        # them all, as far as the helpdesk holds them.
        def reply_target(comment)
          id = comment.external_id
          above = comment.parent_external_id.presence
          LEVELS.times do
            break unless above

            id = above
            above = Inclamo::Comment.known(TIKTOK, id)&.parent_external_id.presence
          end
          id
        end

        # TikTok lists no replies under a hidden comment.
        def under_hidden?(comment)
          above = reply_target(comment)
          above != comment.external_id && comment.post.hidden_comment?(above)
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

        private

        # TikTok's pages do not say what becomes of a reply to a comment nobody sees.
        def reply_refusal(comment)
          return :tiktok_comment_hidden if comment.hidden?

          :first_comment_hidden if under_hidden?(comment)
        end
      end
    end
  end
end
