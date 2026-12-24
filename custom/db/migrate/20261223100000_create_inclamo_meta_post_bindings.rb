# frozen_string_literal: true

# The product or link chosen for a published post or Reel (capability
# meta-post-bindings), one per publication of a source within an account. The
# network's own ids name the publication, not an inbox: a Page connected
# again, to another inbox, finds what was chosen before.
class CreateInclamoMetaPostBindings < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_meta_post_bindings do |t|
      # Covered by the unique index below.
      t.references :account, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :network, null: false
      # Meta's id of the Page or of the Instagram account.
      t.string :source_id, null: false
      t.string :publication_id, null: false
      t.string :product_gid
      t.text :url
      # Raised by every change; a cleared choice keeps its row and its revision.
      t.integer :revision, null: false
      t.references :updated_by, null: true, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end

    add_index :inclamo_meta_post_bindings, [:account_id, :network, :source_id, :publication_id], unique: true,
                                                                                                 name: 'index_inclamo_meta_post_bindings_publication'
    add_index :inclamo_meta_post_bindings, [:account_id, :updated_at]
    add_check_constraint :inclamo_meta_post_bindings, "network IN ('facebook', 'instagram')", name: 'inclamo_meta_post_bindings_network'
    add_check_constraint :inclamo_meta_post_bindings, 'product_gid IS NULL OR url IS NULL', name: 'inclamo_meta_post_bindings_one_choice'
    add_check_constraint :inclamo_meta_post_bindings, 'revision > 0', name: 'inclamo_meta_post_bindings_revision'
  end
end
