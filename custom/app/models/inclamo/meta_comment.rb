# frozen_string_literal: true

# One comment, a shopper's or the store's own (capability meta-comment-intake).
class Inclamo::MetaComment < ApplicationRecord
  # Said to the store; said to another shopper; an answer to a comment that is
  # not known yet; written by the store, from wherever.
  KINDS = %w[question aside unplaced store].freeze
  # Meta's word is final: a deleted comment never comes back.
  STATES = %w[visible hidden deleted].freeze

  belongs_to :source, class_name: 'Inclamo::MetaCommentSource', foreign_key: :meta_comment_source_id, inverse_of: :comments
  belongs_to :thread, class_name: 'Inclamo::MetaCommentThread', inverse_of: :comments, optional: true
  has_many :actions, class_name: 'Inclamo::MetaCommentAction', foreign_key: :comment_id, inverse_of: :comment, dependent: :delete_all

  validates :external_id, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :state, inclusion: { in: STATES }

  scope :waiting, -> { where(kind: 'question', state: 'visible', answered_at: nil) }
  # A comment and those directly under it: on Instagram all of a discussion.
  scope :discussion, ->(first_id) { where(external_id: first_id).or(where(parent_external_id: first_id)) }

  def store?
    kind == 'store'
  end

  def deleted?
    state == 'deleted'
  end
end
