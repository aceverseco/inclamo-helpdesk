# frozen_string_literal: true

# When a dialog was last read up to its marker (capability
# marketplace-replies). Which messages that reading had is told by their keys.
class AddReadAtToInclamoMarketplaceThreads < ActiveRecord::Migration[7.1]
  def change
    add_column :inclamo_marketplace_threads, :read_at, :datetime
  end
end
