# frozen_string_literal: true

module Inclamo
  # TikTok Shop's buyer chat as a channel of the helpdesk (capability
  # tiktok-shop-channel, docs/tiktok-shop-channel.md). One TikTok Shop app of
  # the operator's serves the installation: its key, secret and service id come
  # from the environment, and without them the channel is hidden.
  #
  # Where TikTok's ids live in Chatwoot is said in one place, Mapping. The
  # signed calls to TikTok go through Client (open API) and Token (the
  # authorization server); Signature signs them and checks TikTok's webhooks;
  # Text makes a reply fit TikTok's plain text messages.
  module TiktokShop
    # The conversation attribute that tells the AI agent which channel it
    # answers in (custom_attributes.inclamo_channel).
    CHANNEL = 'tiktok_shop'

    # TikTok's message sender roles (Get Conversation Messages, New message webhook).
    ROLE_BUYER = 'BUYER'
    ROLE_SHOP = 'SHOP'
    ROLE_CUSTOMER_SERVICE = 'CUSTOMER_SERVICE'
    ROLE_SYSTEM = 'SYSTEM'
    ROLE_ROBOT = 'ROBOT'
    # The roles a send may carry (Send Message 202606): the AI agent's replies
    # leave as ROBOT, a person's as CUSTOMER_SERVICE.
    SENDER_ROLE_AGENT = ROLE_ROBOT
    SENDER_ROLE_PERSON = ROLE_CUSTOMER_SERVICE

    # A TEXT message holds at most 2,000 characters (Send Message).
    TEXT_LIMIT = 2000
    # TikTok's status of a product live in the shop's listing.
    LIVE_PRODUCT_STATUS = 'ACTIVATE'

    API_BASE_URL = 'https://open-api.tiktokglobalshop.com'
    AUTH_BASE_URL = 'https://auth.tiktok-shops.com'
    # The seller's authorization page: one for the US market, one for the rest
    # of the world (Authorization overview, "Authorization domains by market").
    AUTHORIZE_URLS = {
      'us' => 'https://services.us.tiktokshop.com/open/authorize',
      'row' => 'https://services.tiktokshop.com/open/authorize'
    }.freeze

    class << self
      def app_key
        env('TIKTOK_SHOP_APP_KEY')
      end

      def app_secret
        env('TIKTOK_SHOP_APP_SECRET')
      end

      def service_id
        env('TIKTOK_SHOP_SERVICE_ID')
      end

      # `us` or `row` (the rest of the world, the default). Anything else
      # leaves the channel unconfigured rather than guessing a market.
      def auth_region
        value = env('TIKTOK_SHOP_AUTH_REGION')&.downcase
        return 'row' if value.nil?

        AUTHORIZE_URLS.key?(value) ? value : nil
      end

      # Whether this installation has a TikTok Shop app. Without one the
      # settings page, the webhook and the callback do nothing.
      def configured?
        app_key.present? && app_secret.present? && service_id.present? && auth_region.present?
      end

      # The page where a seller authorizes the app; `state` comes back on the
      # callback unchanged.
      def authorize_url(state:)
        base = AUTHORIZE_URLS.fetch(auth_region)
        "#{base}?#{URI.encode_www_form(service_id: service_id, state: state)}"
      end

      # Where the open API is called. In the end-to-end environment a stand-in
      # the tests control may take TikTok's place; both variables must be set.
      def api_base_url
        e2e_override('INCLAMO_TIKTOK_SHOP_API_URL') || API_BASE_URL
      end

      def auth_base_url
        e2e_override('INCLAMO_TIKTOK_SHOP_AUTH_URL') || AUTH_BASE_URL
      end

      private

      def env(name)
        ENV.fetch(name, '').strip.presence
      end

      def e2e_override(name)
        value = env(name)
        value if value && ENV['INCLAMO_E2E'] == '1'
      end
    end
  end
end
