# frozen_string_literal: true

# The accounts that belong to a website and not to a Shopify store (capability
# website-account), one row for each: who it was made for, which way, and which
# version of the terms they accepted when. The row is what says that an account
# is one. It holds no email, no name and no network address.
#
# It goes with its account. A deleted user empties its column, and the account
# stays a website account.
class CreateInclamoWebsiteAccounts < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_website_accounts do |t|
      t.references :account, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.references :user, null: true, foreign_key: { on_delete: :nullify }
      # How the person came to it.
      t.string :made_via, null: false
      # The account's language at that moment, as Chatwoot's code.
      t.string :language, null: false
      # Empty only for an account the operator made: nobody accepted anything.
      t.string :terms_version
      t.datetime :terms_accepted_at
      t.datetime :created_at, null: false
    end

    add_check_constraint :inclamo_website_accounts, "made_via IN ('google', 'email', 'operator')", name: 'inclamo_website_accounts_made_via'
    add_check_constraint :inclamo_website_accounts,
                         "(made_via = 'operator') = (terms_version IS NULL) AND (terms_version IS NULL) = (terms_accepted_at IS NULL)",
                         name: 'inclamo_website_accounts_terms'
  end
end
