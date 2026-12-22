# frozen_string_literal: true

module Inclamo
  module Comments
    module Receiving
      # Keeps a comment the helpdesk holds as it is on the platform: its text,
      # whether it is hidden or liked, and its deletion. What the platform did
      # not say (nil) changes nothing.
      module Follow
        module_function

        # `as_of` is when a poll asked for the comment: a comment changed here
        # since then is left to the next poll, or an answer older than an event
        # or an action would undo it. A comment that a poll finds although it
        # counted as deleted is there after all and comes back.
        def seen(comment, remote, as_of: nil)
          return if as_of && comment.updated_at >= as_of
          return (come_back!(comment, remote) if as_of) if comment.deleted_on_platform?

          edited = edited?(comment, remote)
          state = state_of(remote)
          changes = { state: state, liked: remote.liked }.compact
          changes.merge!(text: text_of(remote), edited_at: Time.current) if edited
          moved = state && state != comment.state
          comment.update!(changes)
          settle(comment, comment.hidden? ? 'hide' : 'show') if moved
          Display.refresh!(comment) if edited
        end

        # The platform no longer has the comment. One the store deleted keeps its
        # text, with a mark; one its author deleted loses it, here and in the
        # conversation. The platform does not say who deleted it, so only a
        # deletion made in the helpdesk is the store's, and every other the
        # author's.
        def removed(comment)
          unless comment.deleted_on_platform?
            deleted_here = settle(comment, 'delete')
            if comment.own? || deleted_here
              comment.reload.update!(state: Inclamo::Comment::DELETED_BY_STORE)
            else
              comment.deleted_by_author!
            end
            forget_reply(comment) if comment.own?
          end
          Display.refresh!(comment)
        end

        # The action of this kind on the comment is done when its effect is seen,
        # also when the answer to its call was lost. Answers whether there was one.
        def settle(comment, kind)
          actions = comment.actions.where(kind: kind).where.not(outcome: 'refused').to_a
          actions.select(&:unsettled?).each(&:done!)
          actions.any?
        end

        def come_back!(comment, remote)
          comment.update!(state: state_of(remote) || Inclamo::Comment::VISIBLE, missed_readings: 0,
                          **(Display.shown?(comment) ? { text: text_of(remote) || comment.text } : {}))
          Display.refresh!(comment)
        end

        # The white space may differ between an event and a poll.
        def edited?(comment, remote)
          remote.text.present? && text_of(remote).squish != comment.text.to_s.squish && Display.shown?(comment)
        end

        def text_of(remote)
          remote.text&.delete("\u0000")
        end

        def state_of(remote)
          { true => Inclamo::Comment::HIDDEN, false => Inclamo::Comment::VISIBLE }[remote.hidden]
        end

        # The commenter's comment has no reply of the store any more.
        def forget_reply(comment)
          comment.post.comments.where(reply_external_id: comment.external_id).find_each { |answered| answered.update!(reply_external_id: nil) }
        end
        private_class_method :settle, :come_back!, :edited?, :text_of, :state_of, :forget_reply
      end
    end
  end
end
