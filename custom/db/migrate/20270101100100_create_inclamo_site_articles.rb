# frozen_string_literal: true

# Which article was made of which page of a site (capability
# website-account-agent-connection, Inclamo::SiteArticle). A page is known by
# its site's host and its path, so that a page of another site is another one.
# The digest of what was written tells whether a person has changed the article
# since.
#
# The row goes with its account. When the article is deleted its column is
# emptied and the row stays: the page is known as one the person did not want.
class CreateInclamoSiteArticles < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_site_articles do |t|
      t.references :account, null: false, index: false, foreign_key: { on_delete: :cascade }
      # Without www.
      t.string :host, null: false
      # The path with its query, 1,000 characters at most.
      t.text :ref, null: false
      t.references :article, null: true, foreign_key: { on_delete: :nullify }
      t.string :digest, null: false
      # The page's place in the last answer about any site; empty when it was not
      # among the pages of that one.
      t.integer :position
      t.timestamps
    end
    # By a digest of the path: an index takes no value of 1,000 characters.
    add_index :inclamo_site_articles, 'account_id, host, md5(ref)', unique: true, name: 'index_inclamo_site_articles_on_page'
  end
end
