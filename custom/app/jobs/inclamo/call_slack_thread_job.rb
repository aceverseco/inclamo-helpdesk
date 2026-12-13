# frozen_string_literal: true

# Posts the one Slack message of a call filed for the first time
# (Inclamo::Ai::Calls::SlackThread). The job carries the conversation's id
# only, so nothing of the call waits in the queue. A message Slack does not
# take is written to the log by its error's class and not tried again: the
# call is in the helpdesk either way, and a second try after an answer that
# was lost could post the message twice.
class Inclamo::CallSlackThreadJob < ApplicationJob
  queue_as :medium

  def perform(conversation_id)
    conversation = Conversation.find_by(id: conversation_id)
    return unless conversation

    Inclamo::Ai::Calls::SlackThread.post(conversation)
  end
end
