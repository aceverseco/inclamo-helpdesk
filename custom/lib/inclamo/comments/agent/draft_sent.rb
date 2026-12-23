# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # Tells the agent that a person sent one of its private drafts
      # (docs/ai-connector.md §5.6). The message goes into the person's direct
      # conversation, whose inbox the agent may not be connected to, and the
      # platform's echo may have written it there first, without the agent's mark.
      # So the agent hears of it in an event of its own, once and in both cases.
      # It names the comment and says nothing of its words.
      module DraftSent
        EVENT = 'inclamo_comment_draft_sent'

        module_function

        def announce!(proposal)
          bot = Agent.bot(proposal.account_id)
          return if bot.nil? || bot.outgoing_url.blank?

          # As AgentBotListener delivers Chatwoot's own events.
          AgentBots::WebhookJob.perform_later(bot.outgoing_url, payload(proposal), :agent_bot_webhook, secret: bot.secret, delivery_id: SecureRandom.uuid)
        end

        def payload(proposal)
          conversation = proposal.comment.thread&.conversation
          {
            event: EVENT, account: proposal.account.webhook_data, conversation: conversation && { id: conversation.display_id, inbox_id: conversation.inbox_id },
            comment_id: proposal.comment_id.to_s, action: proposal.action, inclamo_comment: Agent.mark_of(proposal)
          }
        end
        private_class_method :payload
      end
    end
  end
end
