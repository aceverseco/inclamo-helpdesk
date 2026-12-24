# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # When the agent takes no comments or publishes no replies for a time
      # (capability social-comments): the store's ceilings of turns, and the pause
      # of public AI replies when a platform objects. Each is a row the section
      # shows (Inclamo::CommentAgentStop), with the comments that went to the team
      # because of it; an administrator lets the agent go on (lift!).
      module Stops
        Ceiling = Data.define(:kind, :window, :turns)
        CEILINGS = [Ceiling.new('turns_hour', 1.hour, 100), Ceiling.new('turns_day', 1.day, 500)].freeze

        BLOCKED = 'platform_blocked'
        SUPPRESSED = 'platform_suppressed'
        PAUSED_FOR = 1.day
        # So many of the last public AI replies kept from the public pause them.
        SUPPRESSED_TO_PAUSE = 3
        REPLIES_LOOKED_AT = 20

        module_function

        # --- the ceilings of turns --------------------------------------------

        # The ceiling that leaves no turn now, or nil. Asked under the lock of the
        # store's Inclamo::CommentAgent, which also covers the turn's row.
        def reached(account_id, now: Time.current)
          CEILINGS.find { |ceiling| used(account_id, ceiling, now: now) >= ceiling.turns }
        end

        # Turns taken in the ceiling's window, or since an administrator let the
        # agent go on.
        def used(account_id, ceiling, now: Time.current)
          turns_in(account_id, ceiling, now).count
        end

        # A comment went to the team because of the ceiling.
        def passed!(account_id, ceiling, now: Time.current)
          oldest = turns_in(account_id, ceiling, now).minimum(:begun_at)
          count!({ account_id: account_id, kind: ceiling.kind }, window: ceiling.window, ends_at: (oldest || now) + ceiling.window, now: now)
        end

        def turns_in(account_id, ceiling, now)
          lifted = Inclamo::CommentAgentStop.where(account_id: account_id, kind: ceiling.kind).maximum(:lifted_at)
          Inclamo::CommentTurn.taken.where(account_id: account_id, begun_at: [now - ceiling.window, lifted].compact.max..)
        end

        # --- the limits of public replies (Pace) ------------------------------

        def limited!(kind, store:, ends_at:, post: nil, now: Time.current)
          count!({ account_id: store.account_id, kind: kind, comment_account_id: store.id, post_id: post&.id }, window: 1.hour, ends_at: ends_at, now: now)
        end

        # One row for as long as the same thing goes on.
        def count!(what, window:, ends_at:, now:)
          stop = Inclamo::CommentAgentStop.where(what).where(lifted_at: nil).where('ends_at > ?', now - window).order(:id).last
          stop ||= Inclamo::CommentAgentStop.create!(what.merge(started_at: now, ends_at: ends_at))
          stop.update!(ends_at: ends_at, comments_count: stop.comments_count + 1)
          stop
        end

        # --- the pause --------------------------------------------------------

        def pause_of(store, now: Time.current)
          Inclamo::CommentAgentStop.pauses.active(now).where(comment_account_id: store.id).order(:id).last
        end

        # A comment got no public AI reply, and is the team's, because of the pause.
        def passed_by_pause!(stop)
          stop.increment!(:comments_count) # rubocop:disable Rails/SkipsModelValidations
        end

        # Meta blocked something of the account as spam, whoever did it: another
        # automatic reply would make it worse.
        def blocked!(store)
          pause!(store, BLOCKED)
        end

        # The platform keeps a published reply from everybody but its author.
        # `action` is the reply's Inclamo::CommentAction; a person's own reply says
        # nothing about the agent's.
        def suppressed!(action)
          proposal = Inclamo::CommentProposal.replies.find_by(comment_action_id: action.id)
          return if proposal.nil? || proposal.suppressed_at

          proposal.update!(suppressed_at: Time.current)
          pause!(proposal.comment_account, SUPPRESSED) if last_replies(proposal.comment_account).count(&:suppressed_at) >= SUPPRESSED_TO_PAUSE
        end

        # It is public after all, so it counts no more. A pause it led to stays until
        # its time or an administrator ends it.
        def shown!(action)
          Inclamo::CommentProposal.replies.find_by(comment_action_id: action.id)&.update!(suppressed_at: nil)
        end

        # Those before the last pause ended were answered by that pause.
        def last_replies(store)
          before = Inclamo::CommentAgentStop.where(comment_account_id: store.id, kind: SUPPRESSED).order(:id).last
          replies = Inclamo::CommentProposal.replies.done.where(comment_account_id: store.id)
          replies = replies.where('publish_at > ?', before.over_at) if before
          replies.order(publish_at: :desc, id: :desc).limit(REPLIES_LOOKED_AT)
        end

        def pause!(store, kind)
          pause_of(store) || Inclamo::CommentAgentStop.create!(
            account_id: store.account_id, comment_account_id: store.id, kind: kind, started_at: Time.current, ends_at: PAUSED_FOR.from_now
          ).tap { Rails.logger.warn("[inclamo comments] public AI replies of #{store.platform} account #{store.id} are paused: #{kind}") }
        end

        # An administrator lets the agent go on: what was counted counts anew.
        def lift!(stop, user)
          raise NotAllowed, :stop_ends_by_itself unless stop.liftable?

          stop.update!(lifted_at: Time.current, lifted_by: user) if stop.lifted_at.nil?
          stop
        end

        private_class_method :turns_in, :count!, :last_replies, :pause!
      end
    end
  end
end
