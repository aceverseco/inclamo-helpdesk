# frozen_string_literal: true

# Every minute, what the AI's work on comments needs and no other job is there
# for: turns of accounts where the AI may not answer comments any more, turns
# the AI service left unanswered, replies whose sender was cut off or whose time
# has come, and questions nobody has asked about. Without any it is a few queries.
class Inclamo::Meta::CommentTurnsJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    Inclamo::Meta::CommentTurns.end_without_ai
    Inclamo::Meta::CommentTurns.give_up_on_silence
    Inclamo::Meta::CommentDispatch.pick_up_cut_off
    Inclamo::Meta::CommentDispatch.give_up_on_unknown
    Inclamo::Meta::CommentDispatch.due_accounts.each { |account_id| Inclamo::Meta::CommentDispatchJob.perform_later(account_id) }
    Inclamo::Meta::UnaskedQuestions.call
  end
end
