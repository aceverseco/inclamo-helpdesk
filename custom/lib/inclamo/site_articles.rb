# frozen_string_literal: true

module Inclamo
  # Makes articles of the pages of a website in the account's own help center
  # (capability website-account-agent-connection). What a person did is never
  # taken back: only an article that is still as we wrote it is replaced
  # (SiteArticle#untouched?), and one that was deleted is not made again. An
  # article whose page is not among the sent ones stays (SiteArticle.not_sent): a
  # reading that was cut short looks the same as a page that is gone.
  #
  # When no article of this site is left, its pages are forgotten and all are made
  # anew, so that a person who emptied the help center can begin again.
  #
  # The caller holds the row of `move` (SiteMove) locked, in a transaction that
  # all of this is a part of.
  class SiteArticles
    # `host` is the site's, without www.; `pages` have a ref, a title and a content.
    def initialize(move, host:, pages:)
      @move = move
      @account = move.account
      @host = host
      @pages = pages
    end

    # How many pages became what: `made`, `replaced`, `same`, `kept` as a person
    # has them, `deleted` by a person.
    def call
      of_site = SiteArticle.where(account_id: @account.id, host: @host)
      lock_articles(of_site)
      of_site.delete_all unless of_site.joins(article: :portal).exists?
      SiteArticle.where(account_id: @account.id).update_all(position: nil) # rubocop:disable Rails/SkipsModelValidations
      known = of_site.index_by(&:ref)
      @pages.each.with_index(1).map { |page, place| known[page.ref] ? put(known[page.ref], page, place) : make(page, place) }.tally
    end

    private

    # All of them before any row of ours is written, and in the order Chatwoot's
    # bulk actions take them in: a person who deletes one or unpublishes several at
    # this moment comes before or after the move, and neither is refused for it.
    def lock_articles(of_site)
      Article.where(id: of_site.select(:article_id)).order(:id).lock.ids
    end

    def make(page, place)
      article = Article.create!(portal: help_center, author: author, status: :published, title: page.title, content: page.content)
      SiteArticle.create!(account: @account, host: @host, ref: page.ref, article: article, position: place, digest: digest_of(page))
      'made'
    end

    def put(row, page, place)
      row.position = place
      article = held(row)
      result = article ? replace(row, article, page) : 'deleted'
      row.save!
      result
    end

    # As it is now that it is locked. One whose help center was deleted is gone too:
    # Chatwoot removes it a little later.
    def held(row)
      row.article = Article.where(portal_id: Portal.select(:id)).lock.find_by(id: row.article_id)
    end

    def replace(row, article, page)
      return 'kept' unless row.untouched?

      article.assign_attributes(title: page.title, content: page.content)
      changed = article.changed?
      article.author ||= author
      article.save! if article.changed?
      row.digest = digest_of(page)
      changed ? 'replaced' : 'same'
    end

    def digest_of(page)
      SiteArticle.digest_of(page.title, page.content)
    end

    def help_center
      @help_center ||= @move.help_center
    end

    # Whom the account was made for, while they are in it, else its oldest
    # administrator: an article has to have an author.
    def author
      @author ||= @account.users.find_by(id: WebsiteAccount.where(account_id: @account.id).pick(:user_id)) ||
                  @account.administrators.order('account_users.id').first
    end
  end
end
