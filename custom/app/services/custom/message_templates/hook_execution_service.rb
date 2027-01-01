# frozen_string_literal: true

# When Chatwoot's automatic texts of an inbox are sent. Prepended to
# MessageTemplates::HookExecutionService through the extension hook Chatwoot calls
# at the end of the class.
#
# The "unavailable" message of a website chat tells a visitor that nobody is
# here now. While the AI agent holds the conversation and the AI service takes its
# messages somebody is, whatever the hours, so the message is not sent; whoever
# waits when the conversation goes to the team gets it then
# (Inclamo::WebsiteWidget::UnavailableMessage). In every other channel, while the
# connection is failing and once the conversation is the team's, Chatwoot's own
# rule decides alone.
#
# The greeting and the out-of-office text are not created where the platform of an
# external channel does not let them through
# (Inclamo::ExternalChannels::AutomaticTexts).
module Custom::MessageTemplates::HookExecutionService
  private

  # With the conversation's row locked, as the hand-over asks: whichever of the
  # two comes second sees what the first one did.
  def trigger_templates
    connection = Inclamo::WebsiteWidget::UnavailableMessage.connection_for(inbox) if message.incoming?
    return super unless connection

    Conversation.transaction do
      status = Conversation.lock.where(id: conversation.id).pick(:status)
      @inclamo_agent_answers = status == 'pending' && connection.connected?
      super
    end
  end

  def should_send_greeting?
    super && Inclamo::ExternalChannels::AutomaticTexts.allowed?(:greeting, inbox)
  end

  def should_send_out_of_office_message?
    !@inclamo_agent_answers && super && Inclamo::ExternalChannels::AutomaticTexts.allowed?(:out_of_office, inbox)
  end
end
