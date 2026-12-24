# frozen_string_literal: true

# A post or Reel somebody commented on, as Meta showed it last (capability
# meta-comment-intake).
class Inclamo::MetaCommentPost < ApplicationRecord
  KINDS = %w[post reel].freeze

  belongs_to :source, class_name: 'Inclamo::MetaCommentSource', foreign_key: :meta_comment_source_id, inverse_of: :posts
  has_many :threads, class_name: 'Inclamo::MetaCommentThread', foreign_key: :post_id, inverse_of: :post, dependent: :delete_all

  validates :publication_id, presence: true
  validates :kind, inclusion: { in: KINDS }

  # As Inclamo::Meta::Publication#key and Inclamo::MetaPostBinding#key.
  def key
    [source.network, source.source_id, publication_id]
  end
end
