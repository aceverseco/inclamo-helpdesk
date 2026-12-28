# frozen_string_literal: true

# Hands one turn to the AI service, which answers later
# (Inclamo::Meta::CommentTurns.put). The turn's id goes with it, so that a turn
# that came twice is still one. Whoever does not take it leaves the question to
# the team.
class Inclamo::Meta::CommentTurnJob < ApplicationJob
  queue_as :low
  self.enqueue_after_transaction_commit = :always

  # The last time within a minute: a shopper is waiting. A decision may have come
  # while it did not answer the call: that one stands.
  retry_on Inclamo::Ai::Error::NotAnswered, wait: 15.seconds, attempts: 3 do |job, _error|
    turn = Inclamo::MetaCommentTurn.find_by(id: job.arguments.first)
    Inclamo::Meta::CommentTurns.give_up(turn, 'not_answered') if turn
  end

  def perform(turn_id)
    turn = Inclamo::MetaCommentTurn.find_by(id: turn_id)
    Inclamo::Meta::CommentTurns.put(turn) if turn
  end
end
