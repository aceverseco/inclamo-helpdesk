# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # DashboardController: whether the settings menu has the page of the
    # marketplaces, among the installation's settings every dashboard page
    # carries (window.globalConfig). It does where the operator offers a
    # platform, and as long as a shop is connected on the installation, so that
    # it can still be given a new key or disconnected. And whether there may be
    # public questions and reviews (capability rozetka-questions-and-reviews): who
    # has them in the menu is asked for then. A yes or no, nothing of the shops.
    # Prepended in custom/config/overlay.rb.
    module DashboardConfig
      private

      def set_global_config
        super
        @global_config['INCLAMO_MARKETPLACES'] = Marketplaces.offered.any? || Inclamo::MarketplaceConnection.live.exists?
        @global_config['INCLAMO_MARKETPLACE_PUBLIC'] = Marketplaces.public_platforms.any?
      end
    end
  end
end
