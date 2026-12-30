# frozen_string_literal: true

# The "unavailable" message of a website chat tells a visitor that nobody is
# here now. While the AI agent holds the conversation somebody is, whatever the
# hours, so the message Chatwoot decided on is held back. It is sent after all,
# once, when the agent's service does not take what the visitor wrote and the
# conversation goes to the team (Inclamo::Ai::DeliveryRecorder); and a
# connection known to be failing holds nothing back. In every other channel, and
# once the conversation is the team's, Chatwoot's own rule decides alone.
# Prepended to MessageTemplates::HookExecutionService through the extension hook
# Chatwoot calls at the end of the class.
module Custom::MessageTemplates::HookExecutionService
  # The visitor's message the held one would have followed, for a day.
  HELD = 'INCLAMO_UNAVAILABLE_MESSAGE_HELD::%<conversation_id>d'

  # Nothing goes after an answer. The caller has the conversation's row locked.
  def self.send_held(conversation)
    key = format(HELD, conversation_id: conversation.id)
    written = Redis::Alfred.get(key)
    return unless written

    Redis::Alfred.delete(key)
    return if conversation.messages.outgoing.where(private: false).exists?(['id > ?', written.to_i])

    MessageTemplates::Template::OutOfOffice.perform_if_applicable(conversation)
  end

  private

  # With the conversation's row locked, as the agent's delivery that fails has
  # it: whichever of the two comes second sees what the first one did.
  def trigger_templates
    connection = Inclamo::AiConnection.active_for(conversation.account_id) if message.incoming? && inbox.web_widget?
    return super unless connection&.covers?(inbox.id)

    Conversation.transaction do
      @inclamo_held = Conversation.lock.where(id: conversation.id).pick(:status) == 'pending' && connection.connected?
      super
    end
  end

  def should_send_out_of_office_message?
    decided = super
    return decided if @inclamo_held.nil? || !decided

    key = format(HELD, conversation_id: conversation.id)
    @inclamo_held ? Redis::Alfred.set(key, message.id, ex: 1.day.to_i) : Redis::Alfred.delete(key)
    !@inclamo_held
  end
end
