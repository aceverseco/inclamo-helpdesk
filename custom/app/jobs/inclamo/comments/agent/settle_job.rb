# frozen_string_literal: true

# Every minute: turns the agent never finished, replies whose job was lost, and
# actions a stopped process left in the middle (capability social-comments).
class Inclamo::Comments::Agent::SettleJob < ApplicationJob
  # A reply this late has no job any more.
  LATE = 5.minutes
  # The platform's time limits end every call sooner.
  AT_WORK = 10.minutes

  queue_as :scheduled_jobs

  def perform
    Inclamo::Comments::Agent::Turns.settle_overdue!
    taken = Inclamo::CommentProposal.taken
    taken.replies.where(message_id: nil, publish_at: ..LATE.ago).pluck(:id).each { |id| Inclamo::Comments::Agent::PublishReplyJob.perform_later(id) }
    taken.where.not(action: Inclamo::CommentProposal::REPLY).where(updated_at: ..AT_WORK.ago).find_each { |proposal| left_behind(proposal) }
  end

  private

  # It may have been carried out: nobody does it again, and the team looks.
  def left_behind(proposal)
    proposal.update!(state: 'unknown', reason: 'outcome_unknown')
    Inclamo::Comments::Agent::Turns.back_to_team!(proposal)
  end
end
