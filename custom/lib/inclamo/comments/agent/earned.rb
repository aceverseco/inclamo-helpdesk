# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # Whether a category earned public replies without a person (capability
      # social-comments): of its last 50 drafts that a person decided about, at
      # least 95 % were sent without an edit. Counted per store. A draft still
      # waiting, and one whose comment went away, tell nothing yet and are left
      # out; one a person rejected, or answered in words of their own, counts
      # against it.
      module Earned
        DRAFTS = 50
        SHARE = 0.95

        Count = Data.define(:drafts, :unedited) do
          def earned?
            drafts >= DRAFTS && unedited >= (DRAFTS * SHARE).ceil
          end
        end
        NONE = Count.new(drafts: 0, unedited: 0)

        module_function

        # { category => Count } of the account; a category without a decision is absent.
        def counts(account_id)
          decided = Inclamo::CommentProposal.replies.decided.where(account_id: account_id)
          newest = decided.select(:category, "(NOT edited AND state <> 'rejected') AS unedited",
                                  'ROW_NUMBER() OVER (PARTITION BY category ORDER BY decided_at DESC, id DESC) AS place')
          rows = Inclamo::CommentProposal.from(newest, :newest).where('place <= ?', DRAFTS).group(:category)
                                         .pluck(:category, Arel.sql('COUNT(*)'), Arel.sql('COUNT(*) FILTER (WHERE unedited)'))
          rows.to_h { |category, drafts, unedited| [category, Count.new(drafts: drafts, unedited: unedited)] }
        end
      end
    end
  end
end
