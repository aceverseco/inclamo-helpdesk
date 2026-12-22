# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # Gives the store's comments inboxes to the agent, or takes them back, as
      # its switch says (capability social-comments): the change of the "AI agent"
      # page with another choice. The AI service is told first, a Pending
      # conversation of an inbox taken back goes to the team, and the agent's
      # other inboxes stay as they are.
      class Inboxes < Inclamo::Ai::ChangeInboxes
        def initialize(account:, user: nil, client: Inclamo::Ai::ServiceClient.new)
          super(account: account, user: user, inbox_ids: nil, client: client)
        end

        private

        def wanted_inboxes(_record, bot, current)
          comments = Inclamo::CommentAccount.where(account_id: @account.id).where.not(inbox_id: nil).order(:id).pluck(:inbox_id)
          wanted = (current - comments) + (Agent.on?(@account.id) ? comments : [])
          inboxes = @account.inboxes.where(id: wanted).to_a.sort_by { |inbox| wanted.index(inbox.id) }
          another = inboxes.any? { |inbox| current.exclude?(inbox.id) && Inclamo::Ai::InboxChoice.other_provider(inbox, bot.id) }
          raise Inclamo::Ai::Error::InboxHasBot, 'a comments inbox has another bot' if another

          inboxes
        end
      end
    end
  end
end
