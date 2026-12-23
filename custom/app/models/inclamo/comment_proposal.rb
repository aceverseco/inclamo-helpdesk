# frozen_string_literal: true

# An action the AI agent proposed for a comment (capability social-comments):
# what it wrote, whether a person was needed, who decided and how it ended.
# Made only by Inclamo::Comments::Agent::Decision. Its id is the one the agent
# and the dashboard know the action by.
#
#   draft      waits for a person
#   taken      being carried out, or an automatic reply waiting for its moment
#   done       carried out on the platform
#   refused    not done, and may be proposed again
#   failed     a public reply the platform did not take; its message says why
#   unknown    the platform did not answer
#   rejected   a person did not want it
#   withdrawn  its comment is gone or was answered elsewhere, or the reply's
#              moment came when it needed a person
class Inclamo::CommentProposal < ApplicationRecord
  REPLY = 'reply'
  SEND_PRODUCT = 'send_product'
  PRIVATE_MESSAGE = 'private_message'
  HIDE = 'hide'
  LIKE = 'like'
  ACTIONS = [REPLY, SEND_PRODUCT, PRIVATE_MESSAGE, HIDE, LIKE].freeze
  PRIVATE = [SEND_PRODUCT, PRIVATE_MESSAGE].freeze
  STATES = %w[draft taken done refused failed unknown rejected withdrawn].freeze
  # What the platform has, or may have.
  OUT = %w[taken done unknown].freeze

  # What the platform calls the action (Inclamo::CommentAction::KINDS).
  KINDS = {
    REPLY => Inclamo::CommentAction::PUBLIC_REPLY, SEND_PRODUCT => Inclamo::CommentAction::PRIVATE_MESSAGE,
    PRIVATE_MESSAGE => Inclamo::CommentAction::PRIVATE_MESSAGE, HIDE => 'hide', LIKE => 'like'
  }.freeze

  belongs_to :account
  belongs_to :comment_account, class_name: 'Inclamo::CommentAccount'
  belongs_to :comment, class_name: 'Inclamo::Comment'
  belongs_to :comment_action, class_name: 'Inclamo::CommentAction', optional: true
  belongs_to :message, optional: true
  belongs_to :decided_by, class_name: 'User', optional: true

  enum :state, STATES.index_with(&:itself), validate: true

  validates :action, inclusion: { in: ACTIONS }
  validates :category, inclusion: { in: Inclamo::CommentMode::CATEGORIES }
  validates :language, presence: true

  scope :replies, -> { where(action: REPLY) }
  scope :private_ones, -> { where(action: PRIVATE) }
  scope :out, -> { where(state: OUT) }
  # Drafts a person decided about, sent or not.
  scope :decided, -> { where.not(decided_at: nil) }
  # Carried out without a person.
  scope :automatic, -> { where(decided_at: nil) }

  def self.of_thread(thread)
    joins(:comment).where(inclamo_comments: { thread_id: thread.id })
  end

  def self.withdraw!(reason)
    update_all(state: 'withdrawn', reason: reason, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  # The words of the agent go with the comment they were about; that it
  # answered, and how, stays.
  def self.forget_texts!
    update_all(proposed_text: nil, sent_text: nil, introduction: nil, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  def kind
    KINDS.fetch(action)
  end

  def reply?
    action == REPLY
  end

  def private?
    PRIVATE.include?(action)
  end

  # Whether a person sent it, as it was or edited.
  def from_draft?
    decided_by_id.present? && !rejected?
  end
end
