# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Why a file could not be handed to WhatsApp, in the log without secrets.
    # Prepended to Whatsapp::MediaUploadService in custom/config/overlay.rb.
    module SafeUploadLog
      private

      def log_failure(reason)
        super(SafeText.call(reason, @whatsapp_channel))
      end
    end
  end
end
