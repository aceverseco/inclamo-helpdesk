# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Webhooks::WhatsappController: an event of a WhatsApp Cloud number is taken
    # only with Meta's signature. Chatwoot lets unsigned ones through for a
    # number connected by hand without an app secret, and then anyone who knows
    # the number can write as a customer. Prepended in custom/config/overlay.rb.
    module SignedEvents
      private

      # An unknown number is refused too, as in Chatwoot. 360dialog does not sign.
      def meta_signature_verification_required?
        whatsapp_channel.blank? || whatsapp_channel.provider == 'whatsapp_cloud'
      end

      def valid_meta_signature?
        super.tap { |valid| AppSecret.remember_installation(whatsapp_channel) if valid }
      end

      # The number's own app secret, and those of the installation's Meta apps.
      def meta_app_secrets
        [*super, *AppSecret.of_installation].uniq
      end
    end
  end
end
