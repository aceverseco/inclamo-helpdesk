# frozen_string_literal: true

module Inclamo
  module Comments
    # Comments under the videos and photo posts of a store's TikTok account
    # (capability social-comments): the operator's app at TikTok API for Business
    # and its addresses. The app is another one than TikTok Shop's
    # (Inclamo::TiktokShop), and its calls are the "Accounts API".
    #
    # - Connect and Token: the owner of the TikTok account authorizes the app, and
    #   the helpdesk gets tokens of a day, sealed in Inclamo::CommentAuthorization
    #   and renewed by TokenRenewal;
    # - TiktokClient over Api and Quota: the calls;
    # - Signature and WebhookRegistration: TikTok's `comment.update` events;
    # - SuppressedReplies: replies TikTok took and does not show.
    #
    # Comments under ads are read with an advertiser's authorization of its own,
    # and TikTok's one private message to a commenter goes through its messages:
    # neither is here.
    module Tiktok
      API_URL = 'https://business-api.tiktok.com/open_api/v1.3'
      # "TikTok account holder authorization URL" of the app's page in TikTok's
      # portal, with the app's id, its redirect address and the scopes below.
      AUTHORIZE_URL = 'https://www.tiktok.com/v2/auth/authorize'
      # TikTok takes a redirect address only with a slash at its end.
      CALLBACK_PATH = '/inclamo/comments/tiktok/callback/'
      WEBHOOK_PATH = '/inclamo/comments/tiktok/webhook'

      # Without these there is nothing to read or to answer: the account's posts,
      # their comments with the events about them, and what is done with them.
      NEEDED_SCOPES = %w[video.list comment.list comment.list.manage].freeze
      # The account's name beside them, for the inbox and the lists.
      SCOPES = (%w[user.info.basic user.info.username] + NEEDED_SCOPES).freeze

      class << self
        def app_id
          env('TIKTOK_BUSINESS_APP_ID')
        end

        def app_secret
          env('TIKTOK_BUSINESS_APP_SECRET')
        end

        # Whether this installation has the app. Without one nothing of TikTok's
        # comments is offered or received, whatever the platform's switch says.
        def configured?
          app_id.present? && app_secret.present?
        end

        # Where TikTok is called. In the end-to-end environment a stand-in the
        # tests control may take its place; both variables must be set.
        def api_url
          value = env('INCLAMO_TIKTOK_BUSINESS_API_URL')
          value && ENV['INCLAMO_E2E'] == '1' ? value : API_URL
        end

        # As the app's page in TikTok's portal must have it, letter for letter.
        def redirect_uri
          "#{helpdesk_url}#{CALLBACK_PATH}"
        end

        def webhook_url
          "#{helpdesk_url}#{WEBHOOK_PATH}"
        end

        # The page where the owner of a TikTok account authorizes the app; `state`
        # comes back on the callback unchanged. `disable_auto_auth` makes TikTok
        # ask again each time, so that the person sees which account it is.
        def authorize_url(state:)
          "#{AUTHORIZE_URL}?#{URI.encode_www_form(client_key: app_id, scope: SCOPES.join(','), response_type: 'code', redirect_uri: redirect_uri,
                                                  state: state, disable_auto_auth: 1)}"
        end

        # An id TikTok gives as a number or as text; a missing one may be a 0.
        def id(value)
          text = value.to_s
          text unless text.blank? || text == '0'
        end

        # A webhook gives milliseconds, a list seconds, and TikTok's pages do not
        # say which is meant where.
        def time(value)
          number = value.to_i
          return unless number.positive?

          number > 100_000_000_000 ? Time.zone.at(number / 1000, number % 1000, :millisecond) : Time.zone.at(number)
        end

        private

        def helpdesk_url
          ENV.fetch('FRONTEND_URL', '').strip.chomp('/')
        end

        def env(name)
          ENV.fetch(name, '').strip.presence
        end
      end
    end
  end
end
