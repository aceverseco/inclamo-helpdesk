# frozen_string_literal: true

# How Meta names an Instagram account, as its posts said it last: the account
# itself publishes the store's replies there, not the Page it is linked to
# (capability meta-comment-actions). Empty until its first comment is taken in,
# and for a Facebook Page, which goes by the name of its inbox.
class AddUsernameToInclamoMetaCommentSources < ActiveRecord::Migration[7.1]
  def change
    add_column :inclamo_meta_comment_sources, :username, :string
  end
end
