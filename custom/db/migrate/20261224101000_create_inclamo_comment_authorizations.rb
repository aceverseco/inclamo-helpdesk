# frozen_string_literal: true

# The authorization of a TikTok account's owner for the installation's app
# (capability social-comments), one per account of comments. The row stays when
# the authorization ends, without its tokens; it goes with the account.
class CreateInclamoCommentAuthorizations < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_comment_authorizations do |t|
      t.references :comment_account, null: false, foreign_key: { to_table: :inclamo_comment_accounts, on_delete: :cascade }, index: { unique: true }
      # Encrypted by the model (Active Record encryption); never plain text.
      t.text :access_token
      t.datetime :access_token_expires_at
      t.text :refresh_token
      t.datetime :refresh_token_expires_at
      # What the owner allowed, in TikTok's words.
      t.jsonb :scopes, null: false, default: []
      # Why and when it ended: a short code of ours. Empty while it is live.
      t.string :ended_reason
      t.datetime :ended_at
      # Why the last renewal failed: a short code, never an answer or a token.
      t.string :last_error
      # Since when TikTok's events about its comments come to this installation;
      # empty while they do not.
      t.datetime :webhook_since
      t.timestamps
    end
  end
end
