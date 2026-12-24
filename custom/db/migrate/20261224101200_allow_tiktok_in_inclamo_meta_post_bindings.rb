# frozen_string_literal: true

# A video or a photo post of a TikTok account may have a product of the store
# too (capability social-comments), chosen where its comments are read.
class AllowTiktokInInclamoMetaPostBindings < ActiveRecord::Migration[7.1]
  NAME = 'inclamo_meta_post_bindings_network'

  def up
    remove_check_constraint :inclamo_meta_post_bindings, name: NAME
    add_check_constraint :inclamo_meta_post_bindings, "network IN ('facebook', 'instagram', 'tiktok')", name: NAME
  end

  def down
    execute("DELETE FROM inclamo_meta_post_bindings WHERE network = 'tiktok'")
    remove_check_constraint :inclamo_meta_post_bindings, name: NAME
    add_check_constraint :inclamo_meta_post_bindings, "network IN ('facebook', 'instagram')", name: NAME
  end
end
