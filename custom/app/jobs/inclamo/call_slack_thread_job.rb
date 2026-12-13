# frozen_string_literal: true

# Posts the one Slack message of a call filed for the first time
# (Inclamo::Ai::Calls::SlackThread). The job carries the conversation's id
# only, so nothing of the call waits in the queue. A message Slack does not
# take is written to the log by its error's class and not tried again: the
# call is in the helpdesk either way, and a second try after an answer that
# was lost could post the message twice. The one exception is Slack's rate
# limit, which says nothing was posted: the message is tried again after the
# wait Slack names, up to TRIES more times.
#
# It holds Chatwoot's lock on the conversation's Slack messages
# (SendOnSlackJob) while it posts and sets the conversation's thread, so a
# message Chatwoot posts for the same conversation at that moment waits and
# then goes into the call's thread instead of opening a second one.
class Inclamo::CallSlackThreadJob < MutexApplicationJob
  queue_as :medium
  retry_on LockAcquisitionError, wait: 1.second, attempts: 8

  TRIES = 5

  def perform(conversation_id, tries = 0)
    conversation = Conversation.find_by(id: conversation_id)
    return unless conversation

    hook = Inclamo::Ai::Calls::SlackThread.hook(conversation.account)
    return unless hook

    result = nil
    with_lock(format(::Redis::Alfred::SLACK_MESSAGE_MUTEX, conversation_id: conversation.id, reference_id: hook.reference_id)) do
      result = Inclamo::Ai::Calls::SlackThread.post(conversation)
    end
    try_again(conversation_id, tries, result)
  end

  private

  def try_again(conversation_id, tries, result)
    return unless result.is_a?(Inclamo::Ai::Calls::SlackThread::Later)

    if tries >= TRIES
      Rails.logger.warn("[inclamo] call conversation #{conversation_id}: not posted to Slack after #{tries + 1} tries")
      return
    end

    self.class.set(wait: result.seconds.seconds).perform_later(conversation_id, tries + 1)
  end
end
