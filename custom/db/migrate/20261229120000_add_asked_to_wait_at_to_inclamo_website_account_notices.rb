# frozen_string_literal: true

# When the store app, refusing what it was told of a website account, named a
# time to wait itself (capability website-account-notice). An account that is
# suspended or deleted since does not wait that long, and any other change of
# the state waits only then. Empty after every other answer.
class AddAskedToWaitAtToInclamoWebsiteAccountNotices < ActiveRecord::Migration[7.1]
  def change
    add_column :inclamo_website_account_notices, :asked_to_wait_at, :datetime
  end
end
