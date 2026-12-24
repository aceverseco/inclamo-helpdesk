# frozen_string_literal: true

# The comments of one shopper under one publication (capability
# meta-comment-intake), with what the store answered them.
class Inclamo::MetaCommentThread < ApplicationRecord
  belongs_to :account
  belongs_to :source, class_name: 'Inclamo::MetaCommentSource', foreign_key: :meta_comment_source_id, inverse_of: :threads
  belongs_to :post, class_name: 'Inclamo::MetaCommentPost', inverse_of: :threads
  has_many :comments, class_name: 'Inclamo::MetaComment', foreign_key: :thread_id, inverse_of: :thread, dependent: :delete_all

  validates :author_key, :last_comment_at, presence: true

  # Those of the sources a member works with now, set up in this account.
  scope :of_sources, lambda { |account_id, sources|
    setups = Inclamo::MetaCommentSource.where(account_id: account_id, inbox_id: sources.map { |source| source.inbox.id },
                                              [:network, :source_id] => sources.map { |source| [source.network, source.external_id] })
    sources.empty? ? none : where(account_id: account_id, meta_comment_source_id: setups.select(:id))
  }

  # Of a shopper of whom no comment is left in a thread only Meta's id stays, as
  # of the comments themselves: the mark that keeps them from coming back.
  def self.forget_names(ids)
    left = Inclamo::MetaComment.where(thread_id: ids).where.not(kind: 'store').where.not(state: 'deleted')
    where(id: ids).where.not(id: left.select(:thread_id)).where.not(author_name: nil).find_each { |thread| thread.update!(author_name: nil) }
  end
end
