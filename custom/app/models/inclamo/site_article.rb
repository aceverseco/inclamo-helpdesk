# frozen_string_literal: true

# Which article was made of which page of a site (Inclamo::SiteArticles). It
# outlives the article: a page whose article a person deleted is not made again.
class Inclamo::SiteArticle < ApplicationRecord
  # .digest_of an article's live text, as the database makes it.
  LIVE_DIGEST = "encode(sha256(convert_to(articles.title, 'UTF8') || '\\x00' || convert_to(articles.content, 'UTF8')), 'hex')"

  belongs_to :account
  belongs_to :article, optional: true

  # Articles that are there, of pages the last answer did not have: they left the
  # site, were not read this time, or are of another site.
  scope :not_sent, -> { joins(article: :portal).where(position: nil) }

  # Of both, with a character between them that neither can have.
  def self.digest_of(title, content)
    Digest::SHA256.hexdigest("#{title}\0#{content}")
  end

  # Whether the article is still as we wrote it: no person changed it, began to
  # change it or took it from the published ones.
  def untouched?
    article.published? && article.draft_title.nil? && article.draft_content.nil? &&
      digest == self.class.digest_of(article.title, article.content)
  end
end
