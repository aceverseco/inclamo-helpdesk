# frozen_string_literal: true

module Inclamo
  # Whether an account is one without a store (capability account-without-store):
  # it was made for a website (WebsiteAccount), it has no store connection,
  # working or broken, and neither the store app nor the operator tied it to a
  # store (ProvisionedAccount). Asked anew each time and kept nowhere, so that
  # an account that gets a store stops being one at once.
  #
  # Every other account has a store or may get one: one the store app made and
  # whose store is not connected yet, one made by hand, and every account of a
  # self-hosted installation.
  #
  # Until the migrations of a new version have run there may be no table of
  # website accounts, and then no such account either. The database is asked, not
  # the model, which would remember that until the process starts again.
  module WithoutStore
    module_function

    def account?(account_id)
      WebsiteAccount.connection.table_exists?(WebsiteAccount.table_name) &&
        WebsiteAccount.exists?(account_id: account_id) &&
        !ShopifyConnection.exists?(account_id: account_id) &&
        !ProvisionedAccount.exists?(account_id: account_id)
    end
  end
end
