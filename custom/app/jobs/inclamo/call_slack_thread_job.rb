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
# (SendOnSlackJob) while it posts and sets the conversation's thread, for up
# to LOCK_TTL, longer than the client waits for Slack (SlackThread::TIMEOUT),
# so a message Chatwoot posts for the same conversation then waits and goes
# into the call's thread. Chatwoot holds that lock for at most one second
# while it posts (Redis::LockManager::LOCK_TIMEOUT): the job tries again
# LOCK_WAIT after finding the lock held, when Chatwoot has usually set the
# thread, but when Slack answers Chatwoot more slowly than that, the
# conversation can still get a second top-level message.
class Inclamo::CallSlackThreadJob < MutexApplicationJob
  LOCK_TTL = 20.seconds
  LOCK_WAIT = 3.seconds

  queue_as :medium
  retry_on LockAcquisitionError, wait: LOCK_WAIT, attempts: 8

  TRIES = 5

  def perform(conversation_id, tries = 0)
    conversation = Conversation.find_by(id: conversation_id)
    return unless conversation

    hook = Inclamo::Ai::Calls::SlackThread.hook(conversation.account)
    return unless hook

    result = nil
    lock = format(::Redis::Alfred::SLACK_MESSAGE_MUTEX, conversation_id: conversation.id, reference_id: hook.reference_id)
    with_lock(lock, LOCK_TTL) do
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
