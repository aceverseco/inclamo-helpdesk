# frozen_string_literal: true

# The inbox's "unavailable" message for a visitor of a website chat who waits for
# an answer when the AI agent's conversation goes to the team: the agent hands it
# over, a rule does, or the AI service did not take what the visitor wrote
# (Custom::Concerns::Conversation). It is sent outside the business hours, once a
# day in a conversation, whatever other automatic messages the chat had. While the
# agent holds the conversation it is not sent
# (Custom::MessageTemplates::HookExecutionService).
module Inclamo::WebsiteWidget::UnavailableMessage
  # In the message's additional_attributes, for its text says nothing for certain:
  # it may name the visitor, and the team may change it within the day.
  MARK = 'inclamo_unavailable_message'
  # Whoever wrote longer ago waits in the chat no more.
  WAITS = 1.day

  # Prepended to MessageTemplates::Template::OutOfOffice (custom/config/overlay.rb).
  module Marked
    private

    def out_of_office_message_params
      super.merge(additional_attributes: { MARK => true })
    end
  end

  module_function

  # The account's live AI connection when its agent answers in the website's chat.
  def connection_for(inbox)
    connection = Inclamo::AiConnection.active_for(inbox.account_id) if inbox.web_widget?
    connection if connection&.covers?(inbox.id)
  end

  def send_to_who_waits(conversation)
    return unless connection_for(conversation.inbox)

    Conversation.transaction do
      of_the_team = Conversation.open.lock.find_by(id: conversation.id)
      MessageTemplates::Template::OutOfOffice.perform_if_applicable(of_the_team) if of_the_team && waits?(of_the_team)
    end
  end

  def waits?(conversation)
    asked = conversation.last_incoming_message
    return false unless asked&.created_at&.after?(WAITS.ago)

    told_since = [asked.created_at, Time.current.beginning_of_day].min
    conversation.messages.outgoing.where(private: false).where('id > ?', asked.id).none? &&
      conversation.messages.where("created_at >= ? AND additional_attributes ->> ? = 'true'", told_since, MARK).none?
  end
  private_class_method :waits?
end
