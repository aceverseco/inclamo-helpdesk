# frozen_string_literal: true

# A post, a video or an ad with comments (capability social-comments), and the
# store's product a person confirmed for it once. The copy of the product is
# for the post's card; an answer reads its price and stock from the store.
class Inclamo::CommentPost < ApplicationRecord
  # Posts with a publication or a comment in this time are read by the polls.
  ACTIVE_FOR = 30.days

  belongs_to :account
  belongs_to :comment_account, class_name: 'Inclamo::CommentAccount', inverse_of: :posts
  belongs_to :product_confirmed_by, class_name: 'User', optional: true
  has_many :threads, class_name: 'Inclamo::CommentThread', foreign_key: :post_id, inverse_of: :post, dependent: :delete_all
  has_many :comments, class_name: 'Inclamo::Comment', foreign_key: :post_id, inverse_of: :post, dependent: :delete_all

  validates :external_id, presence: true, uniqueness: { scope: :comment_account_id }
  validates :product_title, :product_confirmed_at, presence: true, if: :product_id?

  scope :active, ->(now = Time.current) { where(active_at: (now - ACTIVE_FOR)..) }

  delegate :platform, :platform_rules, to: :comment_account

  def product_confirmed?
    product_id.present?
  end

  # Whether the comment of this id is hidden, for the replies under it. Read once
  # per post: a list asks it for each of its comments.
  def hidden_comment?(external_id)
    @hidden_comments ||= comments.hidden.pluck(:external_id).to_set
    @hidden_comments.include?(external_id)
  end

  # product: { id:, title:, url:, image_url: } as the store's catalogue has it.
  def confirm_product!(product, user:)
    update!(product_id: product.fetch(:id), product_title: product.fetch(:title), product_url: product[:url], product_image_url: product[:image_url],
            product_confirmed_by: user, product_confirmed_at: Time.current)
  end

  def forget_product!
    update!(product_id: nil, product_title: nil, product_url: nil, product_image_url: nil, product_confirmed_by: nil, product_confirmed_at: nil)
  end
end
