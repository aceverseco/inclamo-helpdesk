# frozen_string_literal: true

# Whoever verified a shopper's identity can be deleted, and the verification
# stays without them: it is bound to the shopper's contact, inbox and customer
# (docs/ai-connector.md), and the person who made it is only the record of whom
# to ask. Order actions keep their record the same way.
class LetTheUserOfAnInclamoAiIdentityVerificationGo < ActiveRecord::Migration[7.1]
  TABLE = :inclamo_ai_identity_verifications

  def up
    change_column_null TABLE, :user_id, true
    remove_foreign_key TABLE, :users
    add_foreign_key TABLE, :users, on_delete: :nullify
  end

  # A verification whose person is gone has no place in the table as it was: the
  # shopper is verified again.
  def down
    execute "DELETE FROM #{TABLE} WHERE user_id IS NULL"
    remove_foreign_key TABLE, :users
    add_foreign_key TABLE, :users
    change_column_null TABLE, :user_id, false
  end
end
