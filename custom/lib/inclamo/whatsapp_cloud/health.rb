# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # ::Whatsapp::HealthService: whether the number can send, and if not, why
    # and what to do, as Meta tells it of the number, its WhatsApp account, the
    # business and the app. Added to what the health page is given, under Meta's
    # own names; nil when Meta does not say, and the page is as before.
    # Prepended in custom/config/overlay.rb.
    module Health
      FIELD = 'health_status'
      TIME_LIMIT = 5 # seconds, on top of what the page waits for already

      private

      # The page asks with the business profile, the periodic check without.
      def fetch_health_status_with_error(include_business_profile:)
        health, error = super
        return [health, error] unless include_business_profile

        [health.merge(health_status: sending_status), error]
      end

      def sending_status
        answer = Meta::Client.new(app_secret: nil).object(ERB::Util.url_encode(@channel.provider_config['phone_number_id']),
                                                          params: { fields: FIELD }, token: @access_token, time_limit: TIME_LIMIT)
        status = answer[FIELD]
        return unless status.is_a?(Hash) && status['can_send_message'].present?

        entities = Array(status['entities']).grep(Hash).map { |entity| entity_status(entity) }
        { can_send_message: text(status['can_send_message']), entities: entities }
      rescue Meta::Error => e
        Rails.logger.warn("Inclamo: Meta does not say whether WhatsApp channel #{@channel.id} can send. #{e.message}")
        nil
      end

      def entity_status(entity)
        {
          entity_type: text(entity['entity_type']),
          id: text(entity['id']),
          can_send_message: text(entity['can_send_message']),
          errors: Array(entity['errors']).grep(Hash).map { |error| entity_error(error) },
          additional_info: Array(entity['additional_info']).map { |info| text(info) }
        }
      end

      def entity_error(error)
        {
          error_code: error['error_code'],
          error_description: text(error['error_description']),
          possible_solution: text(error['possible_solution'])
        }
      end

      def text(value)
        SafeText.call(value, @channel)
      end
    end
  end
end
