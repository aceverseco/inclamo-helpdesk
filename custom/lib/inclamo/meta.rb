# frozen_string_literal: true

module Inclamo
  # The published posts and Reels of the Facebook Pages an account connected,
  # and of the Instagram accounts linked to those Pages, each with the one
  # product or link the team chose for it (capability meta-post-bindings);
  # and the comments shoppers write under them: what Meta lets the helpdesk do
  # with them (meta-comment-access), how they come in (meta-comment-intake),
  # where the team reads them (meta-comment-workspace) and what it does about
  # them (meta-comment-actions); what the connected AI service is asked about
  # them (meta-comment-agent) and which of its replies go out by themselves
  # (meta-comment-dispatch). Two things are ever written at Meta: a Page's
  # subscription, and what a person or the AI does about one comment. No post is
  # published, and nothing is answered by itself unless the administrator chose
  # so and the operator has set the limits for it.
  module Meta
    GRAPH_URL = 'https://graph.facebook.com'
    GRAPH_VERSION = 'v25.0'

    # Where Graph is asked. In the end-to-end environment a stand-in the tests
    # control may take Meta's place; both variables must be set.
    def self.graph_url
      override = ENV.fetch('INCLAMO_META_GRAPH_URL', '').strip.presence
      host = override && ENV['INCLAMO_E2E'] == '1' ? override : GRAPH_URL
      "#{host}/#{GRAPH_VERSION}"
    end

    # The id of the installation's Facebook app, or nil when it has none.
    def self.app_id
      GlobalConfigService.load('FB_APP_ID', '').to_s.strip.presence
    end

    # The secret of the installation's Facebook app, or nil when it has none.
    def self.app_secret
      GlobalConfigService.load('FB_APP_SECRET', '').presence
    end

    # What the app says who it is with when it asks for itself, not for a Page
    # or a person. Holds the secret: never to be sent in an address.
    def self.app_token
      id = app_id
      secret = app_secret
      "#{id}|#{secret}" if id && secret
    end
  end
end
