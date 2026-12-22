# frozen_string_literal: true

# An automatic public reply's moment has come
# (Inclamo::Comments::Agent::Publication): two replies of an account stand
# apart, so the second waits for this job.
class Inclamo::Comments::Agent::PublishReplyJob < ApplicationJob
  queue_as :high

  def perform(proposal_id)
    proposal = Inclamo::CommentProposal.find_by(id: proposal_id)
    Inclamo::Comments::Agent::Publication.new(proposal).publish! if proposal
  end
end
