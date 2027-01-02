# frozen_string_literal: true

# Asks the AI about the questions of one thread (Inclamo::Meta::CommentTurns),
# a moment after the last of them: a notice and the refresh that bring the same
# comment, and a shopper who writes twice, make one turn. In the queue of
# comments, behind the private messages.
class Inclamo::Meta::CommentQuestionJob < ApplicationJob
  queue_as :low
  self.enqueue_after_transaction_commit = :always

  def perform(thread_id)
    Inclamo::Meta::UnaskedQuestions.out_of_queue(thread_id)
    thread = Inclamo::MetaCommentThread.find_by(id: thread_id)
    Inclamo::Meta::CommentTurns.ask_now(thread) if thread
  end
end
