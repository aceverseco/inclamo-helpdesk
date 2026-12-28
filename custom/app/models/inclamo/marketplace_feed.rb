# frozen_string_literal: true

# One list the helpdesk reads of a connected shop (capability
# marketplace-connection): where the reading stands and when the next one is
# due. Which lists a shop has is said by its adapter
# (Inclamo::Marketplaces::Adapter.feeds).
class Inclamo::MarketplaceFeed < ApplicationRecord
  belongs_to :connection, class_name: 'Inclamo::MarketplaceConnection', inverse_of: :feeds

  validates :key, presence: true, uniqueness: { scope: :connection_id }
end
