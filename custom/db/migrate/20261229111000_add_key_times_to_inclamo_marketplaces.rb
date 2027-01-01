# frozen_string_literal: true

# What the key a shop has now has brought (capability marketplace-inbound). A
# platform may not say whose a key is, so one of another shop may be entered by
# mistake: what it brought tells nothing of this shop, and is undone when that
# comes out (Inclamo::Marketplaces::ShopNumber).
class AddKeyTimesToInclamoMarketplaces < ActiveRecord::Migration[7.1]
  def up
    # When the present key was entered. The default is for the version before this
    # one, should the installation go back to it.
    add_column :inclamo_marketplace_connections, :key_entered_at, :datetime, null: false, default: -> { 'CURRENT_TIMESTAMP' }
    execute('UPDATE inclamo_marketplace_connections SET key_entered_at = COALESCE(connected_at, created_at)')
    # Where the list stood at that moment; empty where it had not been read.
    add_column :inclamo_marketplace_feeds, :cursor_at_key, :text
    # When the platform first showed the dialog to the key the shop had then.
    add_column :inclamo_marketplace_threads, :shown_at, :datetime
  end

  def down
    remove_column :inclamo_marketplace_threads, :shown_at
    remove_column :inclamo_marketplace_feeds, :cursor_at_key
    remove_column :inclamo_marketplace_connections, :key_entered_at
  end
end
