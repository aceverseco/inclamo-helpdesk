# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Where Chatwoot's WhatsApp services ask Meta. Most of them read
    # WHATSAPP_CLOUD_BASE_URL; in these Meta's address is fixed in the code. In
    # the end-to-end environment they ask where the others do, the stand-in the
    # tests control; both variables must be set. Called again after every reload,
    # when the classes are new (custom/config/overlay.rb).
    module GraphAddress
      FIXED_IN = %w[Whatsapp::FacebookApiClient Whatsapp::HealthService Whatsapp::BusinessProfileService].freeze

      def self.of_stand_in
        ENV['WHATSAPP_CLOUD_BASE_URL'].to_s.strip.presence if ENV['INCLAMO_E2E'] == '1'
      end

      def self.install(services = FIXED_IN.map(&:constantize))
        address = of_stand_in
        return if address.nil?

        services.each do |service|
          service.send(:remove_const, :BASE_URI)
          service.const_set(:BASE_URI, address)
        end
      end
    end
  end
end
