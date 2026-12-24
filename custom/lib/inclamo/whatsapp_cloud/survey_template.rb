# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # The template of the satisfaction survey, which Chatwoot makes by itself
    # (CsatTemplateManagementService).
    module SurveyTemplate
      # Chatwoot deletes the old template first, so a refusal of the new one
      # left the inbox without a survey. Here the old one goes after the new one
      # was made; its name differs, so they do not meet.
      module Replacement
        private

        def delete_existing_template_if_needed
          true
        end

        def update_inbox_csat_config(result)
          replaced = @inbox.csat_config&.dig('template')
          super
          inclamo_delete(replaced) if replaced.present?
        end

        # The new one is in use by now, whatever becomes of the old one.
        def inclamo_delete(template)
          @inbox.twilio_whatsapp? ? delete_existing_twilio_template(template) : delete_existing_whatsapp_template(template)
        rescue StandardError => e
          Rails.logger.error("Inclamo: the replaced survey template of inbox #{@inbox.id} was not deleted: " \
                             "#{SafeText.call(e.message, @inbox.channel)}")
        end
      end

      # A template is made in the business's name and replaces the one in use, so
      # it takes an administrator, as every other setting of the inbox.
      module Guard
        def create
          authorize @inbox, :update?
          super
        end
      end
    end
  end
end
