# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # The list of templates kept with a WhatsApp Cloud API number says what Meta
    # said last: Chatwoot keeps the old list both when Meta has none and when it
    # did not answer, and saves half of one when a page of it fails.
    module TemplateSync
      # Seconds for a list of many pages.
      TIME_LIMIT = 60

      # In place of the sync of Chatwoot's provider service. Its callers, a job
      # and the creation of the inbox, go on without an answer from Meta.
      module Provider
        def sync_templates
          Templates.new(whatsapp_channel, time_limit: TIME_LIMIT).refresh
          true
        rescue Templates::Refused => e
          Rails.logger.warn("[WHATSAPP] Template sync failed for account #{whatsapp_channel.account_id} " \
                            "inbox #{whatsapp_channel.inbox&.id}, the list was kept: #{e.message}")
          false
        end
      end

      # A number moved to another business account has that account's templates.
      # The old ones go in the same save, so none of them can be chosen meanwhile.
      module OfChannel
        extend ActiveSupport::Concern

        included do
          before_update :inclamo_forget_templates, if: :inclamo_business_account_changes?
          after_update_commit :inclamo_read_templates
        end

        private

        def inclamo_business_account_changes?
          provider_config_changed? && [provider_config_was, provider_config].map { |config| config.to_h['business_account_id'].to_s }.uniq.many?
        end

        def inclamo_forget_templates
          self.message_templates = []
          @inclamo_templates_forgotten = true
        end

        # Another save may have followed in the same transaction.
        def inclamo_read_templates
          return unless @inclamo_templates_forgotten

          @inclamo_templates_forgotten = false
          ::Channels::Whatsapp::TemplatesSyncJob.perform_later(self)
        end
      end
    end
  end
end
