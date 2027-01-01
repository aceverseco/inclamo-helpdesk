# frozen_string_literal: true

module Inclamo
  module ExternalChannels
    # Reports of an answer the shop wrote on the platform itself (capability
    # marketplace-inbound). The helpdesk reads it some time after it was given,
    # and only then opens the conversation, while the answer keeps the
    # platform's time. Chatwoot counts a first response from the latest opening
    # or hand-over (app/helpers/reporting_event_helper.rb), so such an answer
    # would have come before the question. Here it counts from the buyer's last
    # message before it. Every other answer, and every answer of a channel that
    # tells us at once (ExternalChannels.answers_read_later?), counts as Chatwoot
    # has it.
    # Prepended to ReportingEventListener by custom/config/overlay.rb.
    module AnswerTimes
      def first_reply_created(event)
        message = extract_message_and_account(event)[0]
        return super unless answered_on_the_platform?(message)

        save_answer_time('first_response', message, message.sender_id)
      end

      def reply_created(event)
        message = extract_message_and_account(event)[0]
        return super unless answered_on_the_platform?(message)

        # As in Chatwoot: an answer nobody waited for is none.
        save_answer_time('reply_time', message, message.conversation.assignee_id) if event.data[:waiting_since].present?
      end

      private

      # Such an answer has no sender, and it is by the sender that Chatwoot knows
      # that not the AI agent alone brought the conversation to its end.
      def create_bot_resolved_event(conversation, _reporting_event)
        return if ExternalChannels.answers_read_later?(conversation.inbox) && Inclamo::Sla::Timers.first_human_reply(conversation)

        super
      end

      def answered_on_the_platform?(message)
        message.content_attributes.to_h['external_echo'].present? && ExternalChannels.answers_read_later?(message.inbox)
      end

      def save_answer_time(name, message, user_id)
        since = asked_at(message)
        reporting_event = ReportingEvent.create!(
          name: name, value: message.created_at.to_i - since.to_i, value_in_business_hours: business_hours(message.inbox, since, message.created_at),
          account_id: message.account_id, inbox_id: message.inbox_id, user_id: user_id, conversation_id: message.conversation_id,
          event_start_time: since, event_end_time: message.created_at
        )
        safe_rollup(reporting_event)
      end

      # The buyer's last message before the answer. Where there is none, or a
      # person answered it before, nobody waited: the answer's own time.
      def asked_at(answer)
        earlier = answer.conversation.messages.where(created_at: ...answer.created_at)
        question = earlier.incoming.reorder(created_at: :desc, id: :desc).first
        return answer.created_at unless question

        between = earlier.outgoing.where(created_at: question.created_at..)
        between.any? { |message| Inclamo::Sla::HumanReply.match?(message) } ? answer.created_at : question.created_at
      end
    end
  end
end
