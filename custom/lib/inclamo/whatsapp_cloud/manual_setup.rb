# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Chatwoot's setup by hand, which also asks for the secret of the Meta app
    # that issued the token. It is proved with Meta twice: when the details are
    # checked, and by the channel itself when it is saved
    # (Custom::Channel::Whatsapp). Prepended in custom/config/overlay.rb.
    module ManualSetup
      # Api::V1::Accounts::Whatsapp::ManualSetupController
      module Controller
        def preview
          details = connection_params.to_h.transform_values { |value| value.to_s.strip }
          found = ::Whatsapp::ManualSetupValidationService.new(**details.symbolize_keys).perform
          AppSecret.owner!(details['access_token'], params.permit(:app_secret)[:app_secret].to_s.strip)
          render json: found
        rescue StandardError => e
          render_setup_error(e)
        end

        private

        def connect_params
          params.permit(:waba_id, :phone_number_id, :access_token, :inbox_name, :app_secret).transform_values { |value| value.to_s.strip }
        end

        def render_setup_error(error)
          problem = SetupError.behind(error)
          message = problem&.message || SafeText.call(error.message, @inbox&.channel, also: params.values_at(:access_token, :app_secret).compact)
          Rails.logger.error "[WHATSAPP MANUAL SETUP] account_id=#{Current.account.id} error=#{error.class}: #{message}"
          render json: { error: problem&.code, message: message }.compact, status: :unprocessable_entity
        end
      end

      # ::Whatsapp::ManualSetupValidationService
      module Validation
        private

        # Meta's tokens are plain letters and digits; no request can carry others.
        def validate_parameters!
          super
          raise ArgumentError, 'Invalid Credentials' unless @access_token.match?(/\A[!-~]+\z/)
        end

        def verify_phone_number_ready!(phone_data)
          super
          Coexistence.refuse!(@phone_number_id, @access_token)
        end
      end

      # ::Whatsapp::ManualSetupService
      module Service
        def initialize(app_secret: nil, **details)
          super(**details)
          @app_secret = app_secret.presence
        end

        private

        # As Chatwoot's, with the app secret in the configuration: the channel
        # is not saved without a proved one.
        def create_channel_and_inbox(preview)
          ActiveRecord::Base.transaction do
            @channel = @account.whatsapp_channels.create!(
              phone_number: preview[:display_phone_number],
              provider: 'whatsapp_cloud',
              provider_config: {
                api_key: @access_token,
                app_secret: @app_secret,
                phone_number_id: preview[:phone_number_id],
                business_account_id: preview[:waba_id],
                source: 'manual_setup_v2'
              }.compact
            )
            @account.inboxes.create!(name: @inbox_name.to_s.strip.presence || preview[:suggested_inbox_name], channel: @channel)
          end
        end
      end
    end
  end
end
