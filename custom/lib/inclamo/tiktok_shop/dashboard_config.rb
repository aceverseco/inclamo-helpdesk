# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # DashboardController: whether this installation has a TikTok Shop app, among
    # the installation's settings every dashboard page carries
    # (window.globalConfig), so that the settings menu offers the channel only
    # then. A yes or no, nothing of the app itself. Prepended in
    # custom/config/overlay.rb.
    module DashboardConfig
      private

      def set_global_config
        super
        @global_config['INCLAMO_TIKTOK_SHOP'] = TiktokShop.configured?
      end
    end
  end
end
