# frozen_string_literal: true

module Inclamo
  module Comments
    module Receiving
      # Keeps a comment the helpdesk holds as it is on the platform: its text,
      # whether it is hidden or liked, and its deletion. What the platform did
      # not say (nil) changes nothing. Each change is made on the comment as it is
      # under its lock: an edit and a deletion may arrive at the same moment, and
      # the text of a deleted comment must not come back with the edit.
      module Follow
        module_function

        # `as_of` is when a poll asked for the comment: a comment changed here
        # since then is left to the next poll, or an answer older than an event
        # or an action would undo it. A comment that a poll finds although it
        # counted as deleted is there after all and comes back.
        def seen(comment, remote, as_of: nil)
          # Most comments of a reading are as they were: those take no lock.
          return unless comment.deleted_on_platform? ? as_of : changes(comment, remote).any?

          comment.with_lock do
            next if as_of && comment.updated_at >= as_of
            next (come_back!(comment, remote) if as_of) if comment.deleted_on_platform?

            follow!(comment, changes(comment, remote))
          end
        end

        # A reading asked for at `as_of` still held these comments: a deletion
        # whose answer was lost before that did not happen, so one that comes later
        # is the author's.
        def still_there(comments, as_of:)
          before = as_of - Inclamo::CommentAction::OPEN_FOR
          Inclamo::CommentAction.unsettled.where(kind: 'delete', comment_id: comments.map(&:id), updated_at: ..before).find_each do |action|
            action.failed!(Error::Refused.new(code: 'not_deleted'))
          end
        end

        # The platform no longer has the comment. One the store deleted keeps its
        # text, with a mark; one its author deleted loses it, here and in the
        # conversation. The platform does not say who deleted it, so only a
        # deletion made in the helpdesk is the store's, and every other the
        # author's.
        def removed(comment)
          comment.with_lock do
            delete!(comment) unless comment.deleted_on_platform?
            Display.refresh!(comment)
          end
        end

        def delete!(comment)
          deleted_here = settle(comment, 'delete')
          if comment.own? || deleted_here
            comment.reload.update!(state: Inclamo::Comment::DELETED_BY_STORE)
          else
            comment.deleted_by_author!
          end
          comment.no_longer_answers! if comment.own?
        end

        # What the platform says that differs from what the helpdesk holds.
        def changes(comment, remote)
          state = state_of(remote)
          changes = {}
          changes[:state] = state if state && state != comment.state
          changes[:liked] = remote.liked unless remote.liked.nil? || remote.liked == comment.liked
          changes.merge!(text: text_of(remote), edited_at: Time.current) if edited?(comment, remote)
          # An event names no sticker, a reading does.
          changes[:attachment_type] = remote.attachment_type if remote.attachment_type && comment.attachment_type.nil? && Display.shown?(comment)
          changes
        end

        def follow!(comment, changes)
          comment.update!(changes)
          settle(comment, comment.hidden? ? 'hide' : 'show') if changes.key?(:state)
          Display.refresh!(comment) if changes.key?(:text) || changes.key?(:attachment_type)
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
        private_class_method :delete!, :changes, :follow!, :settle, :come_back!, :edited?, :text_of, :state_of
      end
    end
  end
end
