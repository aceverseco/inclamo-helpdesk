# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Why a number cannot be connected, or a change of its connection saved, as
    # a code for the dashboard and a sentence for the administrator.
    class SetupError < StandardError
      CODES = %i[app_secret_required app_secret_mismatch number_in_business_app meta_unavailable].freeze

      attr_reader :code

      def initialize(code)
        @code = code
        super(I18n.t(code, scope: 'inclamo.whatsapp_cloud.setup'))
      end

      # The one behind an exception of the setup or of a refused save; nil when
      # it is another fault.
      def self.behind(exception)
        return exception if exception.is_a?(self)
        return unless exception.is_a?(ActiveRecord::RecordInvalid) && exception.record

        code = (exception.record.errors.map(&:type) & CODES).first
        new(code).tap { |error| error.set_backtrace(exception.backtrace) } if code
      end
    end
  end
end
