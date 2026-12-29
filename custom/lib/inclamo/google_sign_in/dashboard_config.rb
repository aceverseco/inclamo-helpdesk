# frozen_string_literal: true

module Inclamo
  module GoogleSignIn
    # DashboardController, which serves the login page too: whether to offer
    # Google there, among the installation's settings every page carries
    # (window.globalConfig). A yes or no, nothing of the client. Prepended in
    # custom/config/overlay.rb.
    module DashboardConfig
      private

      def set_global_config
        super
        @global_config['INCLAMO_GOOGLE_SIGN_IN'] = GoogleSignIn.open?
      end
    end
  end
end
