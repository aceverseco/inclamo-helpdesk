# frozen_string_literal: true

# What is read of a connected shop, each list with a place and a time of its
# own, so that one that fails does not hold another back (capability
# marketplace-connection).
class CreateInclamoMarketplaceFeeds < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_marketplace_feeds do |t|
      t.references :connection, null: false, foreign_key: { to_table: :inclamo_marketplace_connections, on_delete: :cascade }, index: false
      # The adapter's name of the list.
      t.string :key, null: false
      # Where the next reading goes on: the adapter's own text.
      t.text :cursor
      # When the first reading was done; empty until then.
      t.datetime :baseline_at
      t.datetime :next_poll_at
      t.datetime :polled_at
      # Failures in a row.
      t.integer :failures, null: false, default: 0
      # Why the last reading failed: a short code.
      t.string :problem
      t.timestamps
    end

    add_index :inclamo_marketplace_feeds, [:connection_id, :key], unique: true
    add_index :inclamo_marketplace_feeds, :next_poll_at
  end
end
