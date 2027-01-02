# frozen_string_literal: true

# The help center of its own that a website's account has, and the move of its
# site into articles there (capability website-account-agent-connection,
# Inclamo::SiteMove), one row for an account: who asked for the last one and
# when, and what came of it. No text of a page is here.
#
# It goes with its account. A help center or a user that is deleted empties its
# column.
class CreateInclamoSiteMoves < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_site_moves do |t|
      t.references :account, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      # The account's own help center: the only one a move writes to.
      t.references :portal, null: true, foreign_key: { on_delete: :nullify }
      # The wish, which the store app names by its moment; empty while nobody
      # has asked.
      t.datetime :asked_at
      t.references :asked_by, null: true, foreign_key: { to_table: :users, on_delete: :nullify }
      # The moments of the last wishes, this one among them: they are limited.
      t.datetime :last_asked, array: true, null: false, default: []
      # Empty while the wish waits for the app's answer.
      t.datetime :answered_at
      # The last answer: read or unreadable, of which site, why not, and the host
      # that one leads to.
      t.string :outcome
      t.string :site_host
      t.string :reason
      t.string :leads_to
      # What became of the pages (Inclamo::SiteArticles), and those the app left
      # out, by path, title and reason: the first of them, and how many they are.
      t.jsonb :counts, null: false, default: {}
      t.jsonb :left_out, null: false, default: []
      t.integer :left_out_count, null: false, default: 0
      t.timestamps
    end
  end
end
