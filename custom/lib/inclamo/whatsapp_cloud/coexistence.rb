# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # A number that is used in the WhatsApp Business app and through the API at
    # once ("coexistence") cannot be connected: what the merchant writes on the
    # phone would have to be followed here, and it is not. A number connected
    # before is left alone.
    module Coexistence
      FIELD = 'is_on_biz_app'
      ECHOES = 'smb_message_echoes'

      # Asks Meta about the number and raises when it is one of those. When Meta
      # answers but does not tell, the number is let through: the health page
      # names it once Meta does.
      def self.refuse!(phone_number_id, token)
        answer = Meta::Client.new(app_secret: nil).object(ERB::Util.url_encode(phone_number_id), params: { fields: FIELD }, token: token)
        raise SetupError, :number_in_business_app if answer[FIELD] == true
      rescue Meta::Error => e
        raise SetupError, :meta_unavailable if e.silent?

        Rails.logger.warn("Inclamo: Meta does not say whether WhatsApp number #{phone_number_id} is in the Business app. #{e.message}")
      end

      # ::Webhooks::WhatsappEventsJob: what the merchant wrote in the phone app
      # is not taken in, for a number connected before too.
      module IgnoredEchoes
        def handle_message_echo(channel, _params)
          Rails.logger.info("Inclamo: ignored a message of the WhatsApp Business app, channel #{channel.id}")
        end
      end

      # ::Whatsapp::WebhookSetupService: nor asked for.
      module Subscription
        private

        def subscribed_fields
          super - [ECHOES]
        end
      end
    end
  end
end
