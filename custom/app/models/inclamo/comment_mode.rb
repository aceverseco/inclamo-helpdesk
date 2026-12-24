# frozen_string_literal: true

# What the AI agent may do by itself with the comments of one category, as the
# store set it, or as it starts (capability social-comments):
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

  # What nobody needs to see is hidden by the agent. The setup of a Page says of
  # it that spam is skipped and an insult left to the team
  # (Inclamo::Meta::Comments::FIXED): with TEAM_ONLY here the agent would leave
  # both alone, as it says there.
  NUISANCE = { 'spam' => AUTO, 'scam' => AUTO, 'abuse' => AUTO }.freeze
  DEFAULTS = {
    **NUISANCE, 'wants_to_buy' => AUTO, 'product_question' => DRAFT, 'praise' => AUTO, 'order_question' => DRAFT, 'personal_data' => AUTO,
    'complaint' => TEAM_ONLY, 'threat' => TEAM_ONLY, 'competitor' => TEAM_ONLY, 'other_language' => TEAM_ONLY, 'other' => TEAM_ONLY
  }.freeze
  CATEGORIES = DEFAULTS.keys.freeze
  # The two that are chosen for as a Page's comments are set up, by the names
  # they have there (Inclamo::Meta::Comments::CHOSEN).
  CHOSEN_IN_SETUP = { 'product_question' => 'product_question', 'wants_to_buy' => 'link_request' }.freeze

  belongs_to :account
  belongs_to :changed_by, class_name: 'User', optional: true

  validates :category, inclusion: { in: CATEGORIES }, uniqueness: { scope: :account_id }
  validates :mode, inclusion: { in: MODES }

  # The category's mode for the account; not saved while nobody changed it.
  def self.for(account_id, category)
    find_by(account_id: account_id, category: category) || starting(account_id, category)
  end

  # Every category's, in the order of DEFAULTS.
  def self.all_for(account_id)
    set = where(account_id: account_id).preload(:changed_by).index_by(&:category)
    CATEGORIES.map { |category| set[category] || starting(account_id, category) }
  end

  # What the administrator chose in the setup, else the default. Of several
  # Pages and Instagram accounts the most careful choice holds: a mode is the
  # whole store's.
  def self.starting(account_id, category)
    kind = CHOSEN_IN_SETUP[category]
    chosen = kind ? Inclamo::MetaCommentSource.where(account_id: account_id).pluck(:modes).pluck(kind) : []
    automatic = chosen.any? && chosen.all?('automatic')
    mode = DEFAULTS.fetch(category)
    mode = automatic ? AUTO : DRAFT if chosen.any?
    new(account_id: account_id, category: category, mode: mode, automatic_replies: automatic)
  end
  private_class_method :starting

  # Whether the action needs no person.
  def by_itself?(action)
    mode == AUTO && (action != Inclamo::CommentProposal::REPLY || automatic_replies)
  end

  def team_only?
    mode == TEAM_ONLY
  end
end
