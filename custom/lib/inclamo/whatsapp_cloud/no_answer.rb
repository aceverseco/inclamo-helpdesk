# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Chatwoot's providers of WhatsApp let a timeout or a broken connection out,
    # and then the job sends the message again, though WhatsApp may have taken
    # it. Here the message is failed and says so. Prepended to each of them in
    # custom/config/overlay.rb: they define these methods themselves, below
    # their common base.
    module NoAnswer
      FAULTS = Templates::NO_ANSWER

      def send_message(_phone_number, message)
        super
      rescue *FAULTS => e
        inclamo_unanswered(message, "#{e.class} #{e.message}")
      end

      def send_template(_phone_number, _template_info, message)
        super
      rescue *FAULTS => e
        inclamo_unanswered(message, "#{e.class} #{e.message}")
      end

      # The same for the request for a customer's phone number.
      module ContactInfo
        def perform(_identifier, message)
          super
        rescue *FAULTS => e
          inclamo_unanswered(message, "#{e.class} #{e.message}")
        end
      end
    end
  end
end
