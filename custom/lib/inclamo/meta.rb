# frozen_string_literal: true

module Inclamo
  # The published posts and Reels of the Facebook Pages an account connected,
  # and of the Instagram accounts linked to those Pages, each with the one
  # product or link the team chose for it (capability meta-post-bindings);
  # and what Meta lets the helpdesk do with the comments under them
  # (capability meta-comment-access). Of Meta's side only a Page's subscription
  # is ever written: nothing is published, answered or imported.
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
