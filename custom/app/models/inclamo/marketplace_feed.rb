# frozen_string_literal: true

# One list the helpdesk reads of a connected shop (capability
# marketplace-connection): where the reading stands and when the next one is
# due. Which lists a shop has is said by its adapter
# (Inclamo::Marketplaces::Adapter.feeds).
class Inclamo::MarketplaceFeed < ApplicationRecord
  # The `problem` of a list that not every shop has (Feed#optional) and that the
  # platform has never given: nobody's trouble.
  NOT_GIVEN = 'not_given'

  belongs_to :connection, class_name: 'Inclamo::MarketplaceConnection', inverse_of: :feeds

  validates :key, presence: true, uniqueness: { scope: :connection_id }

  scope :in_trouble, -> { where.not(problem: nil).where.not(problem: NOT_GIVEN) }
  # The platform does not give them. ('other' is an error of ours.)
  scope :unanswered, -> { where.not(problem: nil).where.not(problem: 'other') }
  # Those whose turn at that time is still to come.
  scope :not_read_since, ->(time) { where(polled_at: nil).or(where(polled_at: ...time)) }

  # Not one page of it has come.
  def never_read?
    cursor.nil? && baseline_at.nil?
  end

  # Nor has it before the shop was disconnected: that forgets the lists and
  # keeps the dialogs. Each site of a platform has a list of its name.
  def never_given?
    never_read? && connection.threads.where(site: key).none?
  end

  # When this problem began, for one that is found now: nil for none.
  def since(problem)
    problem == self.problem ? problem_at : (Time.current if problem)
  end

  # For the settings page: 'working', 'not_read' until its first reading, or its
  # problem.
  def state
    problem || (never_read? ? 'not_read' : 'working')
  end
end
