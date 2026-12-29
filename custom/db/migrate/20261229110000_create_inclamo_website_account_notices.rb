# frozen_string_literal: true

# What the store app was told of each website account (capability
# website-account-notice, contract in docs/app-website-account.md), one row
# for each: the state it confirmed, the one being said to it, and when to try
# again.
#
# No foreign key: the row outlives its account, because the app is still to be
# told that the account is gone. It goes once the app confirmed that. It holds
# ids, states, codes and times, and of the site's address a digest only.
class CreateInclamoWebsiteAccountNotices < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_website_account_notices do |t|
      t.bigint :account_id, null: false, index: { unique: true }
      # The account's own, which every request names, also when it is gone.
      t.datetime :account_created_at, null: false
      # What the app confirmed last. Empty until it did.
      t.string :confirmed_state
      t.string :confirmed_address
      # What is being said and not confirmed yet, with the request's id.
      t.string :sending_state
      t.uuid :request_id
      # An address the app took no notice of, and when to say it again.
      t.string :unread_address
      t.datetime :address_again_at
      # Requests since the app confirmed something, and what came of the last.
      t.integer :attempts, null: false, default: 0
      t.string :last_code
      t.datetime :next_attempt_at, null: false
      t.datetime :held_until
      t.datetime :stopped_at
      t.datetime :waiting_since
      t.timestamps
    end

    add_check_constraint :inclamo_website_account_notices, "confirmed_state IN ('active', 'suspended')",
                         name: 'inclamo_website_account_notices_confirmed_state'
    add_check_constraint :inclamo_website_account_notices, "sending_state IN ('active', 'suspended', 'erased')",
                         name: 'inclamo_website_account_notices_sending_state'
    add_check_constraint :inclamo_website_account_notices, '(sending_state IS NULL) = (request_id IS NULL)',
                         name: 'inclamo_website_account_notices_request_id'
  end
end
