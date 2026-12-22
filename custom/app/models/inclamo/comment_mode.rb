# frozen_string_literal: true

# What the AI agent may do by itself with the comments of one category, as the
# store set it, or the default (capability social-comments):
#
#   auto       it hides, likes and writes privately by itself; its public reply
#              waits as a draft until `automatic_replies` is on too
#   draft      every action waits for a person
#   team_only  it does nothing; the comment is the team's
#
# A complaint is never hidden, whatever its mode (Inclamo::Comments::Agent::Policy).
class Inclamo::CommentMode < ApplicationRecord
  AUTO = 'auto'
  DRAFT = 'draft'
  TEAM_ONLY = 'team_only'
  MODES = [AUTO, DRAFT, TEAM_ONLY].freeze

  DEFAULTS = {
    'spam' => AUTO, 'scam' => AUTO, 'abuse' => AUTO, 'wants_to_buy' => AUTO, 'product_question' => DRAFT, 'praise' => AUTO,
    'order_question' => DRAFT, 'personal_data' => AUTO, 'complaint' => TEAM_ONLY, 'threat' => TEAM_ONLY, 'competitor' => TEAM_ONLY,
    'other_language' => TEAM_ONLY, 'other' => TEAM_ONLY
  }.freeze
  CATEGORIES = DEFAULTS.keys.freeze

  belongs_to :account
  belongs_to :changed_by, class_name: 'User', optional: true

  validates :category, inclusion: { in: CATEGORIES }, uniqueness: { scope: :account_id }
  validates :mode, inclusion: { in: MODES }

  # The category's mode for the account; not saved while it is the default.
  def self.for(account_id, category)
    find_by(account_id: account_id, category: category) || new(account_id: account_id, category: category, mode: DEFAULTS.fetch(category))
  end

  # Every category's, in the order of DEFAULTS.
  def self.all_for(account_id)
    set = where(account_id: account_id).preload(:changed_by).index_by(&:category)
    CATEGORIES.map { |category| set[category] || new(account_id: account_id, category: category, mode: DEFAULTS.fetch(category)) }
  end

  # Whether the action needs no person.
  def by_itself?(action)
    mode == AUTO && (action != Inclamo::CommentProposal::REPLY || automatic_replies)
  end

  def team_only?
    mode == TEAM_ONLY
  end
end
