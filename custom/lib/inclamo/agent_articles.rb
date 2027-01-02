# frozen_string_literal: true

module Inclamo
  # What the AI agent of a website's account answers from (capability
  # website-account-agent-connection): the account's published articles as they are
  # live, of every help center and language. An unpublished change is not in it, and
  # moves nothing either: the app is not told of one.
  #
  # Whole articles until they have LIMIT characters or are MOST; one that does not
  # fit is passed over, and the next is tried. First those a person wrote or changed,
  # the last changed first, so that what somebody just wrote is always used. Then
  # those that are as a move of the site wrote them (SiteArticle), in the order of
  # its last answer, and last those that answer did not have.
  class AgentArticles
    # Of titles and texts together (docs/app-website-account.md, part 1).
    LIMIT = 40_000
    # The agent reads a few words more around each article, which LIMIT does not count.
    MOST = 500

    FROM_SITE = <<~SQL.squish.freeze
      LEFT JOIN inclamo_site_articles AS page ON page.article_id = articles.id AND page.digest = #{SiteArticle::LIVE_DIGEST}
    SQL
    ORDER = <<~SQL.squish.freeze
      page.id IS NOT NULL, CASE WHEN page.id IS NULL THEN articles.updated_at END DESC, page.position NULLS LAST, articles.id
    SQL

    Listed = Struct.new(:id, :title, :characters)

    # Those of a help center that was deleted are gone: Chatwoot removes them a
    # little later.
    def self.published(account_id)
      Article.published.joins(:portal).where(account_id: account_id)
    end

    def initialize(account)
      @account = account
    end

    # [{ id:, title:, content: }], as the app is sent them.
    def texts
      rows = self.class.published(@account.id).where(id: chosen.map(&:id)).pluck(:id, :title, :content).index_by(&:first)
      chosen.filter_map { |article| rows[article.id] }.map { |id, title, content| { id: id, title: title, content: content } }
    end

    def chosen
      choice.first
    end

    # Those there was no room for, in the same order.
    def left_out
      choice.last
    end

    private

    # By their lengths: no text is read for it.
    def choice
      @choice ||= begin
        room = LIMIT
        places = MOST
        listed.partition { |article| places.positive? && article.characters <= room && (places -= 1) && (room -= article.characters) }
      end
    end

    def listed
      characters = 'char_length(articles.title) + char_length(articles.content)'
      self.class.published(@account.id).joins(FROM_SITE).order(Arel.sql(ORDER)).pluck(:id, :title, Arel.sql(characters))
          .map { |row| Listed.new(*row) }
    end
  end
end
