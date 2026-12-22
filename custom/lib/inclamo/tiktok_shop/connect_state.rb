# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # The `state` of a seller's authorization (capability tiktok-shop-channel;
    # TikTok's Authorization overview, "State parameter"): signed, single use and
    # bound to the browser that pressed Connect (Inclamo::ConnectState). It lives
    # as long as TikTok's authorization code.
    module ConnectState
      LIFETIME = 30.minutes
      COOKIE = 'inclamo_tiktok_shop_connect'
      COOKIE_PATH = '/inclamo/tiktok-shop/callback'
      STATE = Inclamo::ConnectState.new(purpose: 'inclamo tiktok shop connect state', key: 'INCLAMO_TIKTOK_SHOP_STATE::%<digest>s',
                                        cookie: COOKIE, cookie_path: COOKIE_PATH, lifetime: LIFETIME)

      module_function

      def issue(...)
        STATE.issue(...)
      end

      def cookie_for(...)
        STATE.cookie_for(...)
      end

      def take(...)
        STATE.take(...)
      end
    end
  end
end
