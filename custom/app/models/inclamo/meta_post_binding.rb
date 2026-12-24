# frozen_string_literal: true

# The one product or link the team chose for a published post or Reel of a
# Facebook Page or an Instagram account (capability meta-post-bindings), or for
# a post of a TikTok account in its comments (capability social-comments). The
# product is a Shopify id only: what it is called and whether it can be sold
# is the store's to say. A cleared choice keeps its row, so that its revision
# never repeats and an editor left open cannot bring the old choice back.
class Inclamo::MetaPostBinding < ApplicationRecord
  NETWORKS = %w[facebook instagram tiktok].freeze
  PRODUCT_GID = %r{\Agid://shopify/Product/\d+\z}
  # A write is stamped a moment before others can read it.
  SETTLED_IN = 10.seconds

  belongs_to :account
  belongs_to :updated_by, class_name: 'User', optional: true

  validates :network, inclusion: { in: NETWORKS }
  validates :source_id, :publication_id, presence: true
  validates :product_gid, format: { with: PRODUCT_GID }, allow_nil: true
  validates :revision, numericality: { only_integer: true, greater_than: 0 }
  validate :one_choice, :web_link

  # The bindings of these Inclamo::Meta::Source.
  scope :of_sources, lambda { |account_id, sources|
    next none if sources.empty?

    where(account_id: account_id, [:network, :source_id] => sources.map { |source| [source.network, source.external_id] })
  }

  # The time up to which everything written can be read now: who asks for the
  # changes since then misses none, and may get the latest ones twice.
  def self.checked_at
    SETTLED_IN.ago.utc
  end

  def choice
    { product_gid: product_gid, url: url }
  end

  def chosen?
    choice.values.any?
  end

  # As Inclamo::Meta::Publication#key.
  def key
    [network, source_id, publication_id]
  end

  private

  def one_choice
    errors.add(:base, 'a publication has a product or a link, not both') if product_gid && url
  end

  def web_link
    errors.add(:url, 'must be a web address') if url && Inclamo::Meta::WebLink.normalize(url).nil?
  end
end
