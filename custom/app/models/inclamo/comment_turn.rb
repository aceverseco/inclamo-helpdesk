# frozen_string_literal: true

# One comment of a person given to the AI agent, or passed over to the team
# instead (capability social-comments, Inclamo::Comments::Agent::Turns). The
# comment waits for the agent while its turn is open and its conversation is
# Pending: a conversation the team took has open turns no more, whatever the
# rows still say.
class Inclamo::CommentTurn < ApplicationRecord
  STATES = %w[open finished passed].freeze
  # A turn that never began: the AI service may keep a comment 30 minutes in
  # its queue before it takes it.
  BEGINS_WITHIN = 40.minutes
  # After the last thing the agent asked or did.
  SILENT_FOR = 10.minutes

  belongs_to :account
  belongs_to :comment, class_name: 'Inclamo::Comment'

  enum :state, STATES.index_with(&:itself), validate: true

  # Those that count against the store's ceilings.
  scope :taken, -> { where.not(state: 'passed') }
  scope :waiting, -> { where(state: 'open') }
  scope :overdue, ->(now = Time.current) { waiting.where(due_at: ..now) }

  def self.of_thread(thread)
    joins(:comment).where(inclamo_comments: { thread_id: thread.id })
  end

  # The agent asked about the comment, or did something with it.
  def heard!
    update!(due_at: SILENT_FOR.from_now)
  end

  def finish!(result)
    update!(state: 'finished', result: result, finished_at: Time.current)
  end
end
