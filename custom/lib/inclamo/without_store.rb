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
  module WithoutStore
    module_function

    def account?(account_id)
      WebsiteAccount.exists?(account_id: account_id) &&
        !ShopifyConnection.exists?(account_id: account_id) &&
        !ProvisionedAccount.exists?(account_id: account_id)
    end
  end
end
