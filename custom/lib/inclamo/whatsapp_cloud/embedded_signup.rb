# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Meta's Embedded Signup: connecting a number in Meta's own window. Offered
    # only to the accounts the operator names; the setup by hand never depends
    # on it. The modules are prepended in custom/config/overlay.rb.
    module EmbeddedSignup
      # Ids separated by commas, or `*`; empty by default.
      ACCOUNTS_VARIABLE = 'INCLAMO_WHATSAPP_EMBEDDED_SIGNUP_ACCOUNTS'

      def self.offered_to?(account_id)
        accounts = ENV.fetch(ACCOUNTS_VARIABLE, '').split(',').map(&:strip).compact_blank
        account_id.present? && (accounts.include?('*') || accounts.include?(account_id.to_s))
      end

      # DashboardController: without Meta's app id the dashboard offers only the
      # setup by hand. A page that is not of an account carries none.
      module DashboardConfig
        SETTINGS = %w[WHATSAPP_APP_ID WHATSAPP_CONFIGURATION_ID].freeze

        private

        def set_global_config
          super
          account_id = request&.path.to_s[%r{\A/app/accounts/(\d+)(?:/|\z)}, 1]
          SETTINGS.each { |name| @global_config[name] = '' } unless EmbeddedSignup.offered_to?(account_id)
        end
      end

      # Api::V1::Accounts::Whatsapp::AuthorizationsController: the same on the
      # server, for administrators only. Chatwoot asks for one only when an
      # inbox that exists is connected again.
      module Guard
        private

        def ensure_embedded_signup_enabled
          raise Pundit::NotAuthorizedError unless Current.account_user&.administrator? && EmbeddedSignup.offered_to?(Current.account.id)
          return super unless ActiveModel::Type::Boolean.new.cast(params[:is_coexistence])

          render json: { success: false, error: SetupError.new(:number_in_business_app).message }, status: :unprocessable_entity
        end

        def render_embedded_signup_error(error)
          super(SetupError.behind(error) || error)
        end
      end

      # ::Whatsapp::ChannelCreationService saves the number along with its inbox,
      # which hides why the number was refused.
      module ChannelCreation
        private

        def create_inbox(channel)
          channel.save!
          super
        end
      end
    end
  end
end
