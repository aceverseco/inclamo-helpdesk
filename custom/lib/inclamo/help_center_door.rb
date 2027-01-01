# frozen_string_literal: true

module Inclamo
  # Who is let into a help center from outside (capability
  # website-account-agent-connection). The articles of a website's account are
  # what its AI agent answers from, and may be copies of a whole site, so
  # strangers see them only once the account has opened its help center
  # (`archived`, which Chatwoot has and its dashboard does not look at), and only
  # while the account is active. It is asked here for every page, whichever way a
  # help center is found.
  #
  # Every other account's help centers are as Chatwoot serves them, but one whose
  # account is gone: until Chatwoot's job has removed it, nothing says whose it was.
  #
  # Where the accounts are made by the store app, all share the helpdesk's address:
  # the analytics an administrator added to a help center, of any account, are on
  # the pages of its own domain alone.
  module HelpCenterDoor
    module_function

    def open?(portal)
      account = portal.account
      return false unless account

      !of_a_website?(account) || (account.active? && !portal.archived?)
    end

    # The table is asked for first: a new image may run before its migrations,
    # and the help centers of stores go on then.
    def of_a_website?(account)
      WebsiteAccount.connection.table_exists?(WebsiteAccount.table_name) && WebsiteAccount.account?(account)
    end

    # Before everything else on every public page of a help center
    # (Public::Api::V1::Portals::BaseController): one that is closed answers as one
    # that does not exist.
    module Pages
      extend ActiveSupport::Concern

      included do
        prepend_before_action :leave_out_analytics
        # The first of all.
        prepend_before_action :pass_help_center_door
      end

      private

      def pass_help_center_door
        closed = help_centers_asked_for.reject { |portal| HelpCenterDoor.open?(portal) }
        return if closed.empty?

        # Chatwoot looks for the help center no more once it is set.
        @portal = closed.find { |portal| previews_an_article_of?(portal) }
        raise ActiveRecord::RecordNotFound unless @portal
      end

      # The team's own look at one article (ArticlePreview), on that article's own
      # page: only there the article asked for is the one the address names.
      def previews_an_article_of?(portal)
        controller_name == 'articles' && action_name == 'show' && portal.account&.active? && ArticlePreview.of?(portal, params)
      end

      def leave_out_analytics
        return unless DomainHelper.chatwoot_domain?(request.host)

        portal = @portal || Portal.find_by(slug: params[:slug])
        return unless portal && (Provisioning.enabled? || HelpCenterDoor.of_a_website?(portal.account))

        # What is loaded for this request, not what the help center has.
        portal.config = portal.config.to_h.except('analytics')
        @portal = portal
      end

      # Chatwoot serves the one of the domain for some addresses and the one of
      # the slug for others.
      def help_centers_asked_for
        by_domain = Portal.find_by(custom_domain: request.host) unless DomainHelper.chatwoot_domain?(request.host)
        [Portal.find_by(slug: params[:slug]), by_domain].compact.uniq
      end
    end

    # Prepended to DashboardController: on the domain of a help center its page is
    # the help center's home.
    module OnItsDomain
      private

      def render_hc_if_custom_domain
        portal = Portal.find_by(custom_domain: request.host) unless request.host == URI.parse(ENV.fetch('FRONTEND_URL', '')).host
        raise ActiveRecord::RecordNotFound if portal && !HelpCenterDoor.open?(portal)

        super
      end
    end

    # Prepended to the two controllers that give a visitor's page the chat's
    # configuration, which names the help center of its inbox and the articles it
    # links to. A closed one is none there.
    module Widget
      private

      def set_web_widget
        super
        inbox = @web_widget&.inbox
        return unless inbox&.portal

        # What is loaded for this request, not what the inbox has.
        inbox.association(:portal).target = nil unless HelpCenterDoor.open?(inbox.portal)
      end
    end
  end
end
