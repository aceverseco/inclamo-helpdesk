# frozen_string_literal: true

module Inclamo
  # What the page of the AI agent shows of an account of a website (capability
  # website-account-agent-connection): why the agent answers or is silent, what it
  # answers from, how the last move of the site went, and whether the help center is
  # open.
  #
  # The helpdesk knows all of it by itself but for `app`, what the store app said of
  # its side (WebsiteAccountNotices::Question#answer); without that the rest is shown
  # as it stands. `connect_asked_at` is when the app was asked to connect the agent
  # again and may still be at it.
  class WebsiteAgentPage
    # Why a page of the site is named as one that did not fit. The other reasons of
    # the app are pages nobody could have read.
    NO_ROOM = %w[too_long too_many].freeze

    def initialize(account, app: {}, connect_asked_at: nil)
      @account = account
      @app = app || {}
      @connect_asked_at = connect_asked_at
      @move = SiteMove.of(account)
      @help_center = @move.help_center
    end

    def facts
      { status: status, paused_until: @app.dig(:agent, :until), paused_by: @app.dig(:agent, :paused_by), allowance: @app[:allowance],
        articles: articles, site: site, move: last_move, move_again_at: @move.next_at, help_center: help_center }
    end

    # The first that is true, nil when nothing is known: whether the app serves the
    # account at all, then what stops the agent here, then the app's side. That a
    # person disconnected it comes before that there is no article: with the first
    # one published it would not start by itself.
    def status
      return 'off' if app_state == 'off'
      return 'disconnected' if disconnected?
      return 'no_article' if chosen.chosen.empty?

      silent_here || on_the_app
    end

    # The site's host as people write it, nil for an account without one.
    def site
      widget = websites.order(:id).first&.channel
      origin = WebsiteAccountNotices::SiteAddress.new(widget&.website_url).origin
      SiteHost.shown(origin.delete_prefix('https://')) if origin
    end

    private

    def app_state
      @app.dig(:agent, :state)
    end

    def connection
      return @connection if defined?(@connection)

      @connection = AiConnection.find_by(account_id: @account.id)
    end

    # And was not asked to be connected again since.
    def disconnected?
      return false unless connection&.disconnected?

      @connect_asked_at.nil? || @connect_asked_at <= connection.disconnected_at
    end

    def websites
      @account.inboxes.where(channel_type: 'Channel::WebWidget')
    end

    def silent_here
      # It is being connected again.
      return 'starting' if connection&.disconnected?
      return 'no_chat' unless websites.exists?
      return unless connection
      return 'in_no_chat' unless websites.exists?(id: connection.answering_inbox_ids)

      'failing' if connection.failing?
    end

    # An account that was never connected waits for the app, whatever that says.
    def on_the_app
      return app_state if %w[paused starting].include?(app_state)
      return 'answers' if connection

      'starting' if app_state
    end

    def chosen
      @chosen ||= AgentArticles.new(@account)
    end

    def articles
      published = AgentArticles.published(@account.id)
      {
        used: chosen.chosen.size,
        drafts: Article.draft.joins(:portal).where(account_id: @account.id).count,
        changed: published.where('draft_title IS NOT NULL OR draft_content IS NOT NULL').count,
        left_out: named(chosen.left_out.map(&:id))
      }
    end

    # What the page needs to name articles and lead to them, in the order given.
    def named(ids)
      rows = Article.joins(:portal).where(id: ids).pluck(:id, :title, 'portals.slug', :locale).index_by(&:first)
      rows.values_at(*ids).compact.map { |id, title, slug, locale| { id: id, title: title, portal: slug, locale: locale } }
    end

    # Nil while nobody has asked for one.
    def last_move
      return unless @move.asked_at
      return { state: waiting_for } if @move.waiting?

      host = @move.site_host && SiteHost.shown(@move.site_host)
      return { state: 'read', host: host, **read } if @move.outcome == 'read'

      moved = @move.reason == 'moved'
      { state: moved ? 'moved' : 'unreadable', host: host, leads_to: (SiteHost.shown(@move.leads_to) if moved) }
    end

    def waiting_for
      @move.asked_at + SiteMove::ANSWER_WITHIN > Time.current ? 'reading' : 'late'
    end

    def read
      counts = @move.counts
      no_room = @move.left_out.select { |page| NO_ROOM.include?(page['reason']) }
      {
        articles: counts.values_at('made', 'replaced', 'same').compact.sum,
        kept: counts.values_at('kept', 'deleted').compact.sum,
        no_room: no_room.map { |page| page['title'].presence || page['ref'] },
        not_found: named(not_found_but(no_room).pluck(:article_id))
      }
    end

    # Articles whose page was not among those sent. One there was no room for was
    # found, and is named as that.
    def not_found_but(no_room)
      of_account = SiteArticle.where(account_id: @account.id)
      of_account.where.not(id: of_account.where(host: @move.site_host, ref: no_room.pluck('ref'))).not_sent.order(:id)
    end

    def help_center
      { portal: @help_center.slug, locale: @help_center.default_locale, domain: @help_center.custom_domain, open: !@help_center.archived?,
        published: @help_center.articles.published.count }
    end
  end
end
