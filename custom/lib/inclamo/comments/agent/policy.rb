# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # What the agent may propose for a comment of a category at all, before the
      # store's mode says whether a person is needed (capability
      # social-comments). The answers to spam, to an order question and to
      # somebody's own data have no public text in any mode, and a complaint is
      # never hidden.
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

        # `mode` is the category's Inclamo::CommentMode. The reason, or nil.
        def refusal(mode, action)
          return 'complaint_not_hidden' if mode.category == COMPLAINT && action == Inclamo::CommentProposal::HIDE
          return 'team_only' if mode.team_only?

          'not_offered' unless ACTIONS.fetch(mode.category).include?(action)
        end
      end
    end
  end
end
