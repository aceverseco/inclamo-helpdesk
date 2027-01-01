# frozen_string_literal: true

# Whom an account of a hosted helpdesk asked to join it (capability
# account-invitation, Inclamo::Invitation), one row for an account and an
# address: who asked, and the place the person would have. Of the link in the
# letter it has a part that opens nothing by itself.
#
# It goes with its account, with whoever invited and with the user who said yes;
# Inclamo::ProvisioningEventsCleanupJob removes the ones that are over.
class CreateInclamoInvitations < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_invitations do |t|
      t.references :account, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :inviter, null: false, foreign_key: { to_table: :users, on_delete: :cascade }
      # Who said yes; empty while it waits for an answer.
      t.references :user, null: true, foreign_key: { on_delete: :cascade }
      t.string :email, null: false, index: true
      # What the inviter calls the person: proposed on the page, no more.
      t.string :name
      # As account_users has them, with the same defaults.
      t.integer :role, null: false, default: 0
      t.integer :availability, null: false, default: 0
      t.boolean :auto_offline, null: false, default: true
      t.string :nonce, null: false, index: { unique: true }
      # When its letter goes to the mailbox: at once, or in its turn.
      t.datetime :letter_at, null: false
      t.datetime :created_at, null: false, index: true
    end
    add_index :inclamo_invitations, [:account_id, :email], unique: true
  end
end
