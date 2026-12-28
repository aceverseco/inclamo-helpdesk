# frozen_string_literal: true

# The inbox's "unavailable" message tells a customer that nobody is here now.
# While the AI agent holds the conversation somebody is, whatever the hours, so
# the message is not sent; once the conversation is the team's, Chatwoot's own
# rule decides. Prepended to MessageTemplates::HookExecutionService through the
# extension hook Chatwoot calls at the end of the class.
module Custom::MessageTemplates::HookExecutionService
  private

  def should_send_out_of_office_message?
    super && !inclamo_held_by_ai_agent?
  end

  # A conversation is the agent's while it is Pending in an inbox the agent
  # answers in (capability ai-reply-ownership).
  def inclamo_held_by_ai_agent?
    conversation.pending? && Inclamo::AiConnection.active_for(conversation.account_id)&.covers?(conversation.inbox_id)
  end
end
