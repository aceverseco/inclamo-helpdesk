# frozen_string_literal: true

require Rails.root.join('custom/spec/support/meta_comment_stubs')
require Rails.root.join('custom/spec/support/ai_service_stubs')

# The AI's turns on comments as its answers leave them, without the AI service.
module MetaTurnStubs
  include AiServiceStubs

  # A turn on the comment as the thread and the post are now, a draft unless said.
  def ai_turn(comment, state: 'draft', text: 'Yes, 99 EUR', **facts)
    thread = comment.thread.reload
    thread.turns.create!(comment: comment, covers: [comment.id], asked_by: 'comment', state: state, category: 'product_question', text: text,
                         language: 'en', thread_revision: thread.owner_revision, binding_revision: thread.post.chosen_revision, **facts)
  end

  # What became of a turn.
  def ending(turn)
    turn.reload.slice(:state, :problem).values
  end
end

RSpec.configure { |config| config.include MetaTurnStubs }
