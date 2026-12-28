# frozen_string_literal: true

# When a dialog was last read up to its marker (capability
# marketplace-replies). Where a platform counts more messages than it shows,
# this tells which of those shown it has got since: a reply of ours is one.
class AddReadAtToInclamoMarketplaceThreads < ActiveRecord::Migration[7.1]
  def change
    add_column :inclamo_marketplace_threads, :read_at, :datetime
  end
end
