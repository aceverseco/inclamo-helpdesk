# frozen_string_literal: true

# Since when a list has its problem (capability prom-bigl-chat): where one key
# opens several sites, the settings page tells of each by itself.
class AddProblemAtToInclamoMarketplaceFeeds < ActiveRecord::Migration[7.1]
  def change
    add_column :inclamo_marketplace_feeds, :problem_at, :datetime
  end
end
