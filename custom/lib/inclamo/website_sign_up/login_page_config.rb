# frozen_string_literal: true

module Inclamo
  module WebsiteSignUp
    # DashboardController, which serves the login page too: whether that page
    # links to the sign-up page (window.globalConfig), and on a hosted
    # installation never to Chatwoot's own, which is closed there
    # (ClosedRegistration). And whether this is one, for the profile page
    # (ChangedAddress). Prepended in custom/config/overlay.rb.
    module LoginPageConfig
      private

      def set_global_config
        super
        @global_config['ENABLE_ACCOUNT_SIGNUP'] = false if Provisioning.enabled?
        @global_config['INCLAMO_HOSTED'] = Provisioning.enabled?
        @global_config['INCLAMO_WEBSITE_SIGN_UP'] = WebsiteSignUp.open?
      end
    end
  end
end
