# frozen_string_literal: true

# A post, a video or an ad with comments (capability social-comments). The product
# or link a person chose for it is the publication's own (#bound), whether it was
# chosen here or on the page of published posts.
class Inclamo::CommentPost < ApplicationRecord
  # Posts with a publication or a comment in this time are read by the polls.
  ACTIVE_FOR = 30.days

  belongs_to :account
  belongs_to :comment_account, class_name: 'Inclamo::CommentAccount', inverse_of: :posts
  has_many :threads, class_name: 'Inclamo::CommentThread', foreign_key: :post_id, inverse_of: :post, dependent: :delete_all
  has_many :comments, class_name: 'Inclamo::Comment', foreign_key: :post_id, inverse_of: :post, dependent: :delete_all

  validates :external_id, presence: true, uniqueness: { scope: :comment_account_id }

  scope :active, ->(now = Time.current) { where(active_at: (now - ACTIVE_FOR)..) }

  delegate :platform, :platform_rules, to: :comment_account

  attr_writer :bound

  # Reads the choices of many posts at once.
  def self.read_bound(posts)
    return if posts.empty?

    places = posts.map { |post| [post.account_id, *post.place.to_h.values] }
    found = Inclamo::MetaPostBinding.where([:account_id, :network, :source_id, :publication_id] => places).includes(:updated_by)
                                    .index_by { |one| [one.account_id, *one.key] }
    posts.each_with_index { |post, index| post.bound = found[places[index]] }
  end

  # The publication as Inclamo::Meta names it: both sides hold the platform's ids.
  def place
    Inclamo::Meta::PublicationRef::Place.new(network: platform, source_id: comment_account.external_id, publication_id: external_id)
  end

  # The Inclamo::MetaPostBinding of the post, or nil. Read once per record.
  def bound
    return @bound if defined?(@bound)

    @bound = Inclamo::MetaPostBinding.find_by(account_id: account_id, **place.to_h)
  end

  # Shopify's global id of the product a person chose, or nil.
  def product_id
    bound&.product_gid
  end

  # Whether a person has chosen anything: then nothing is suggested.
  def decided?
    bound&.chosen? || false
  end

  def reload(*)
    remove_instance_variable(:@bound) if defined?(@bound)
    super
  end

  # Whether the comment of this id is hidden, for the replies under it. Read once
  # per post: a list asks it for each of its comments.
  def hidden_comment?(external_id)
    @hidden_comments ||= comments.hidden.pluck(:external_id).to_set
    @hidden_comments.include?(external_id)
  end
end
