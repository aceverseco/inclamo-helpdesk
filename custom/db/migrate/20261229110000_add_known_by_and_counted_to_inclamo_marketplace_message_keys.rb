# frozen_string_literal: true

# How the id of a reply's part is known, and up to where a dialog was read
# (capability marketplace-replies). `known_by`: nothing where only the platform's
# answer named the part, "shown" once the dialog has shown it, "guessed" where a
# message that looks like it gave it its id. `counted`: the message was there
# when the dialog was last read up to its marker. Where a platform counts more
# messages than it shows, this tells which of them are new.
class AddKnownByAndCountedToInclamoMarketplaceMessageKeys < ActiveRecord::Migration[7.1]
  def change
    change_table :inclamo_marketplace_message_keys, bulk: true do |t|
      t.string :known_by
      t.boolean :counted, null: false, default: false
    end
  end
end
