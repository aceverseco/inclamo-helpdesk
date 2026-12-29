# frozen_string_literal: true

module Inclamo
  # Chatwoot's own registration on a hosted installation (one with the store
  # app's shared secret): closed, whatever the setting in the super-admin
  # console says and also for a pending installation of Chatwoot's own Shopify
  # app. An account there is made on the store app's request, by the operator or
  # on our sign-up page (WebsiteSignUp). Any other installation has Chatwoot's
  # behaviour. Each module is prepended in custom/config/overlay.rb.
  module ClosedRegistration
    # GlobalConfigService, which every way of registering asks.
    module Setting
      def account_signup_enabled?
        !Provisioning.enabled? && super
      end
    end

    # Api::V1::AccountsController, whose registration has a way past it.
    module Form
      private

      def pending_shopify_signup?
        !Provisioning.enabled? && super
      end
    end

    # DeviseOverrides::OmniauthCallbacksController, Chatwoot's own way through
    # Google, which has the same one.
    module Google
      private

      def account_signup_allowed?
        !Provisioning.enabled? && super
      end
    end

    # DeviseTokenAuth::RegistrationsController, the sign-in library's own, which
    # no page uses: what it asks first of a new registration.
    module Library
      private

      def validate_sign_up_params
        raise ActionController::RoutingError, 'Not Found' if Provisioning.enabled?

        super
      end
    end
  end
end
