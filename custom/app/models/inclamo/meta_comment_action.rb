# frozen_string_literal: true

# A reply, a hiding or a deletion the helpdesk asked Meta for (capability
# meta-comment-actions). `unknown` is a call Meta never answered: it may have
# been carried out, so it is looked up and never repeated by itself.
class Inclamo::MetaCommentAction < ApplicationRecord
  KINDS = %w[reply hide show delete].freeze
  STATES = %w[sending done refused unknown].freeze

  belongs_to :comment, class_name: 'Inclamo::MetaComment', inverse_of: :actions
  belongs_to :user, optional: true

  validates :operation_id, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :state, inclusion: { in: STATES }
end
