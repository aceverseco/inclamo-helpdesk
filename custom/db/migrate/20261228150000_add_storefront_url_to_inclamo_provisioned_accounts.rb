# frozen_string_literal: true

# The website address last named for the store, by the store app or by Shopify
# (capability app-storefront-chat). An inbox that carries it follows the store
# to its next address; an inbox with any other address is the team's. Empty
# until an address is named: nothing is filled in for the stores there are.
class AddStorefrontUrlToInclamoProvisionedAccounts < ActiveRecord::Migration[7.1]
  def change
    add_column :inclamo_provisioned_accounts, :storefront_url, :string, null: true
  end
end
