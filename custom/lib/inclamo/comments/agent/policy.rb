# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # What the agent may propose for a comment of a category at all, before the
      # store's mode says whether a person is needed (capability
      # social-comments). The answers to spam, to an order question and to
      # somebody's own data have no public text in any mode, and a complaint is
      # never hidden.
      #
      # The agent names the category in every call, so one comment may be named
      # several. Then the strictest of their modes holds, a complaint among them is
      # not hidden, and none gets a public answer that one of them has not: or a
      # refused action would go through under another name.
      module Policy
        COMPLAINT = 'complaint'

        ACTIONS = {
          'spam' => %w[hide], 'scam' => %w[hide], 'abuse' => %w[hide], 'threat' => %w[hide],
          'personal_data' => %w[private_message hide], 'order_question' => %w[private_message],
          'wants_to_buy' => %w[reply send_product private_message like], 'product_question' => %w[reply send_product private_message like],
          'praise' => %w[reply like], 'complaint' => %w[reply private_message], 'competitor' => %w[reply hide],
          'other_language' => %w[reply send_product private_message like], 'other' => %w[reply private_message hide like]
        }.freeze

        module_function

        # The Inclamo::CommentMode of each category the comment was named so far, in
        # a refused call too, and of the one it is named now.
        def modes(comment, category = nil)
          categories = comment.proposals.distinct.pluck(:category) | [category].compact
          categories.map { |one| Inclamo::CommentMode.for(comment.account_id, one) }
        end

        # The reason, or nil. `category` is the one named now.
        def refusal(modes, category, action)
          return 'complaint_not_hidden' if action == Inclamo::CommentProposal::HIDE && modes.any? { |mode| mode.category == COMPLAINT }
          return 'team_only' if modes.any?(&:team_only?)

          asked = action == Inclamo::CommentProposal::REPLY ? modes.map(&:category) : [category]
          'not_offered' unless asked.all? { |one| ACTIONS.fetch(one).include?(action) }
        end

        # Whether the action needs no person.
        def by_itself?(modes, action)
          modes.all? { |mode| mode.by_itself?(action) }
        end
      end
    end
  end
end
