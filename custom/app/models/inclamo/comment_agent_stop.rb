# frozen_string_literal: true

# A time in which the AI agent did not take the store's comments, or did not
# answer them in public, and why (capability social-comments,
# Inclamo::Comments::Agent::Stops):
#
#   turns_hour, turns_day          the ceilings of its turns for the store
#   replies_post, replies_account  the limits of its public replies in an hour
#   platform_blocked               the platform took something for spam
#   platform_suppressed            the platform kept replies from the public
class Inclamo::CommentAgentStop < ApplicationRecord
  CEILINGS = %w[turns_hour turns_day].freeze
  LIMITS = %w[replies_post replies_account].freeze
  PAUSES = %w[platform_blocked platform_suppressed].freeze
  KINDS = [*CEILINGS, *LIMITS, *PAUSES].freeze
  # An administrator may let the agent go on; a limit of replies ends by itself.
  LIFTABLE = [*CEILINGS, *PAUSES].freeze

  belongs_to :account
  belongs_to :comment_account, class_name: 'Inclamo::CommentAccount', optional: true
  belongs_to :post, class_name: 'Inclamo::CommentPost', optional: true
  belongs_to :lifted_by, class_name: 'User', optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :started_at, :ends_at, presence: true

  scope :pauses, -> { where(kind: PAUSES) }
  scope :active, ->(now = Time.current) { where(lifted_at: nil).where('ends_at > ?', now) }

  def liftable?
    LIFTABLE.include?(kind)
  end

  # When what it counted counts anew.
  def over_at
    lifted_at || ends_at
  end
end
