# frozen_string_literal: true

# Meta's notice that something happened to a comment (capability
# meta-comment-intake). It names the comment and holds nothing of it.
class Inclamo::MetaCommentEvent < ApplicationRecord
  VERBS = %w[written changed removed].freeze
  KEPT_FOR = 7.days

  validates :network, inclusion: { in: Inclamo::MetaCommentSource::NETWORKS }
  validates :source_id, :comment_id, :sent_at, presence: true
  validates :verb, inclusion: { in: VERBS }
end
