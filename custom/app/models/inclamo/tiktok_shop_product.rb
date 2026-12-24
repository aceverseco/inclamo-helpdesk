# frozen_string_literal: true

# One SKU of a connected shop's TikTok listing (capability
# tiktok-shop-channel). Only a live product (TikTok's ACTIVATE) may be sent as
# a product card; its price and stock are TikTok's.
class Inclamo::TiktokShopProduct < ApplicationRecord
  belongs_to :connection, class_name: 'Inclamo::TiktokShopConnection', inverse_of: :products

  validates :product_id, :sku_id, presence: true
  validates :sku_id, uniqueness: { scope: :connection_id }

  scope :live, -> { where(status: Inclamo::TiktokShop::LIVE_PRODUCT_STATUS) }

  def live?
    status == Inclamo::TiktokShop::LIVE_PRODUCT_STATUS
  end
end
