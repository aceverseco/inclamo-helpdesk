# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # DashboardController: whether this installation has a TikTok Shop app, among
    # the installation's settings every dashboard page carries
    # (window.globalConfig), so that the settings menu offers the channel only
    # then. A yes or no, nothing of the app itself. In the same way, whether
    # comments of any platform are on (capability social-comments): only then
    # does the dashboard ask what the account may use of them. Prepended in
    # custom/config/overlay.rb.
    module DashboardConfig
      private

      def set_global_config
        super
        @global_config['INCLAMO_TIKTOK_SHOP'] = TiktokShop.configured?
        @global_config['INCLAMO_COMMENTS'] = Inclamo::Comments.platforms.any?
      end
    end
  end
end
