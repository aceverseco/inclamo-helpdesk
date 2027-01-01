# frozen_string_literal: true

# Which mailbox a website account was made for, so one mailbox gets one account
# however its address is spelled (Inclamo::Provisioning::Mailbox): a keyed
# digest, never the address. The accounts made before get it from their user.
#
# Not unique: whoever left their account may have a second one.
class AddMailboxDigestToInclamoWebsiteAccounts < ActiveRecord::Migration[7.1]
  # The tables alone, without the models' callbacks.
  class StoredAccount < ActiveRecord::Base
    self.table_name = 'inclamo_website_accounts'
  end

  class StoredUser < ActiveRecord::Base
    self.table_name = 'users'
  end

  def up
    add_column :inclamo_website_accounts, :mailbox_digest, :string
    add_index :inclamo_website_accounts, :mailbox_digest
    StoredAccount.reset_column_information

    StoredAccount.where.not(user_id: nil).find_each do |row|
      email = StoredUser.where(id: row.user_id).pick(:email)
      row.update!(mailbox_digest: Inclamo::Provisioning::Mailbox.digest(email)) if email.present?
    end
  end

  def down
    remove_column :inclamo_website_accounts, :mailbox_digest
  end
end
