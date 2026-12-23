# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # How the AI agent does in a store's comments, in two shares counted from what
      # the helpdesk keeps anyway (capability social-comments): of the first comments
      # that came since the switch was turned on, those it acted on in time, a draft
      # included; of the first it hid by itself, those the team showed again. Reads
      # only; counts, no text and no name. What a turn costs is known to the AI
      # service alone, so here is only how many there were.
      #
      # A comment whose contact was deleted has left no turn and no proposal, and is
      # not counted.
      module Trial
        COMMENTS = 100
        HIDDEN = 50
        IN_TIME = 5.minutes

        module_function

        def report(account_id)
          { comments: comments(account_id), hidden: hidden(account_id), turns: Inclamo::CommentTurn.taken.where(account_id: account_id).count }
        end

        # `passed` got no turn (a ceiling, a comment without words); `left` got one
        # and nothing was done, as with a complaint, which is the team's by the
        # store's settings.
        def comments(account_id)
          turns = Inclamo::CommentTurn.where(account_id: account_id).order(:begun_at, :id).limit(COMMENTS).includes(:comment).to_a
          acted = Inclamo::CommentProposal.where(comment_id: turns.map(&:comment_id)).where.not(state: 'refused').group(:comment_id).minimum(:created_at)
          passed, given = turns.partition(&:passed?)
          in_time, late = given.select { |turn| acted.key?(turn.comment_id) }.partition { |turn| acted[turn.comment_id] - turn.comment.first_read_at <= IN_TIME }
          { counted: turns.size, needed: COMMENTS, in_time: in_time.size, late: late.size, left: given.size - in_time.size - late.size, passed: passed.size,
            share: share(in_time.size, turns.size) }
        end

        # Shown again here, or in the platform's own app.
        def hidden(account_id)
          hides = Inclamo::CommentProposal.done.automatic.where(account_id: account_id, action: Inclamo::CommentProposal::HIDE).where.not(comment_action_id: nil)
                                          .order(:id).limit(HIDDEN).includes(:comment).to_a
          back = hides.count { |hide| hide.comment.visible? || shown_after?(hide) }
          { counted: hides.size, needed: HIDDEN, brought_back: back, share: share(back, hides.size) }
        end

        def shown_after?(hide)
          Inclamo::CommentAction.done.where(comment_id: hide.comment_id, kind: 'show').exists?(['id > ?', hide.comment_action_id])
        end

        def share(part, whole)
          (part * 100.0 / whole).round(1) if whole.positive?
        end
        private_class_method :comments, :hidden, :shown_after?, :share
      end
    end
  end
end
