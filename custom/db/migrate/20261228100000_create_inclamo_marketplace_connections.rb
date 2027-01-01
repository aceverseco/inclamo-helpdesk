# frozen_string_literal: true

# A shop on a marketplace an account connected with a key made in the
# marketplace's cabinet (capability marketplace-connection). The row is kept
# after a disconnection, so that the shop comes back to the same inbox. A shop
# is connected once on the installation: the two partial unique indexes hold
# that, whatever the application does, one by the key and one by the shop's own
# number where the platform tells it.
class CreateInclamoMarketplaceConnections < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_marketplace_connections do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      # The API inbox that carries the shop's conversations.
      t.references :inbox, null: true, foreign_key: { on_delete: :nullify }, index: { unique: true }
      t.string :platform, null: false
      # The shop's name, as the administrator gave it.
      t.string :name, null: false
      # The platform's own number of the shop; empty while it is not known.
      t.string :external_account_id
      # An HMAC of the key with the installation's secret: the same key is known
      # by it, the key cannot be read from it.
      t.string :credential_digest
      # The key, encrypted by the model (Active Record encryption); never plain text.
      t.text :credentials
      t.datetime :credential_expires_at
      # For a platform with a sign-in: when the right to renew the key ends.
      t.datetime :renewal_expires_at
      # What a platform needs to know of the connection beside the key. Nothing secret.
      t.jsonb :options, null: false, default: {}
      # connected, refused (the platform no longer takes the key), disconnected
      t.string :status, null: false, default: 'connected'
      # Messages written before this moment are the shop's past.
      t.datetime :started_at, null: false
      # Why the last call failed: a short code, never a body or a key.
      t.string :problem
      t.datetime :problem_at
      t.datetime :last_success_at
      t.datetime :connected_at
      t.datetime :disconnected_at
      t.timestamps
    end

    add_index :inclamo_marketplace_connections, [:platform, :credential_digest], unique: true, where: "status <> 'disconnected'",
                                                                                 name: 'index_inclamo_marketplace_connections_on_key'
    add_index :inclamo_marketplace_connections, [:platform, :external_account_id],
              unique: true, where: "status <> 'disconnected' AND external_account_id IS NOT NULL",
              name: 'index_inclamo_marketplace_connections_on_shop'
  end
end
