# frozen_string_literal: true

module Inclamo
  module Meta
    # DashboardController: whether this installation offers comments to any
    # account, among the installation's settings every dashboard page carries
    # (window.globalConfig), so that no other installation asks about its own.
    # Prepended in custom/config/overlay.rb.
    module DashboardConfig
      private

      def set_global_config
        super
        @global_config['INCLAMO_META_COMMENTS'] = Comments.any_offered?
      end
    end
  end
end
