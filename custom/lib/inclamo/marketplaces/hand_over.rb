# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # The conversations the AI agent has in a shop's inbox go to the team
    # (capability marketplace-inbound): nothing it writes reaches the buyers any
    # more, and it would not learn of what they write. Called with the shop's
    # row locked, in the transaction that stops it; Chatwoot's hand-over events
    # leave once that is saved.
    module HandOver
      module_function

      def all!(inbox_id)
        return unless inbox_id

        given = Conversation.pending.where(inbox_id: inbox_id).order(:id).ids.filter_map { |id| give!(id) }
        ActiveRecord.after_all_transactions_commit { given.each(&:dispatch_bot_handoff_event) }
      end

      # Each in a savepoint: one that Chatwoot refuses to save does not keep the
      # shop from being stopped.
      def give!(id)
        ActiveRecord::Base.transaction(requires_new: true) do
          Conversation.pending.lock.find_by(id: id)&.tap { |conversation| conversation.bot_handoff!(dispatch_event: false) }
        end
      rescue ActiveRecord::RecordInvalid
        Rails.logger.warn("[inclamo] conversation #{id} of a stopped shop could not be given to the team")
        nil
      end
    end
  end
end
