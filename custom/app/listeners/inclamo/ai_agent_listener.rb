# frozen_string_literal: true

# What the helpdesk does around the AI agent's conversations (design D5, D8):
# - a person's public reply, or a person becoming the assignee, opens a pending
#   conversation of a connected inbox with Chatwoot's own handover, so the
#   agent gets `conversation_status_changed` and stops. Chatwoot's Community
#   Edition does not do this itself (app/models/message.rb:423-433);
# - a message of the agent that WhatsApp or an external channel
#   (Inclamo::ExternalChannels) did not deliver opens its conversation the same
#   way: the customer waits, and the agent may never learn of it. An external
#   channel may find that out minutes later, when the conversation is resolved:
#   then it is opened again, unless somebody has written since or a person has
#   closed it;
# - a reply of the connection's bot is the time the agent last answered.
# A private note changes nothing. Runs in a job (Custom::AsyncDispatcher), so
# the conversation is read again before it is changed.
class Inclamo::AiAgentListener < BaseListener
  def message_created(event)
    message, account = extract_message_and_account(event)
    return unless message.outgoing?

    connection = Inclamo::AiConnection.active_for(account.id)
    return unless connection&.covers?(message.inbox_id)

    if connection.agent_bot?(message.sender)
      Inclamo::AiConnection.record_reply(connection.id, at: message.created_at)
    elsif message.sender.is_a?(User) && !message.private?
      hand_over(message.conversation_id)
    end
  end

  # Only the change that failed the message: a later one of the same message
  # must not open a conversation the agent has got again.
  def message_updated(event)
    message, account = extract_message_and_account(event)
    return unless event.data[:previous_changes]&.key?('status') && undelivered_answer_handed_over?(message)

    connection = Inclamo::AiConnection.active_for(account.id)
    return unless connection&.covers?(message.inbox_id) && connection.agent_bot?(message.sender)

    hand_over_once(message)
  end

  def assignee_changed(event)
    conversation, account = extract_conversation_and_account(event)
    connection = Inclamo::AiConnection.active_for(account.id)
    return unless connection&.covers?(conversation.inbox_id)

    hand_over(conversation.id, assigned: true)
  end

  private

  def hand_over(conversation_id, assigned: false)
    conversation = Conversation.find_by(id: conversation_id)
    return unless conversation&.pending?
    return if assigned && conversation.assignee_id.blank?

    conversation.bot_handoff!
  end

  # A public message that failed in an inbox where nobody else would notice.
  def undelivered_answer_handed_over?(message)
    return false unless message.outgoing? && !message.private? && message.failed?

    message.inbox.channel_type == 'Channel::Whatsapp' || Inclamo::ExternalChannels.for(message.inbox).present?
  end

  # Several messages of one answer fail at the same moment, each in a job of
  # its own. The event goes out after the commit, as for a person's take-over.
  def hand_over_once(message)
    taken = Conversation.transaction do
      pending = Conversation.pending.lock.find_by(id: message.conversation_id)
      pending ? pending.tap { pending.bot_handoff!(dispatch_event: false) } : opened_again(message)
    end
    taken&.dispatch_bot_handoff_event
  end

  # As Chatwoot hands over, which it does with a Pending conversation only.
  def opened_again(message)
    return unless Inclamo::ExternalChannels.for(message.inbox)

    conversation = Conversation.resolved.lock.find_by(id: message.conversation_id)
    return unless conversation && !closed_by_a_person?(conversation) && last_word?(conversation, message)

    conversation.update!(status: :open, ai_assignee: nil, waiting_since: conversation.waiting_since || Time.current)
    conversation
  end

  # Blocking a customer closes the conversation too. One that a person had, and
  # that nobody closed by hand, was the person's to the end.
  def closed_by_a_person?(conversation)
    by = conversation.additional_attributes.to_h[Custom::Concerns::Conversation::RESOLVED_BY]
    conversation.muted? || by == 'User' || (by.nil? && conversation.assignee_id.present?)
  end

  # Neither the customer nor a person has written since; a rule's text and the
  # agent's own do not count.
  def last_word?(conversation, message)
    since = conversation.messages.where(id: (message.id + 1).., private: false, message_type: %i[incoming outgoing])
    since.all? { |one| one.outgoing? && (one.sender_type == message.sender_type || one.content_attributes['automation_rule_id'].present?) }
  end
end
