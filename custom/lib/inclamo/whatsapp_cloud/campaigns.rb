# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Campaigns over WhatsApp: one template sent to every contact with a label.
    # Closed unless the operator names the account, on the server as well as in
    # the dashboard. Campaigns of live chat and SMS never depend on it. The
    # modules are prepended in custom/config/overlay.rb.
    module Campaigns
      ACCOUNTS_VARIABLE = 'INCLAMO_WHATSAPP_CAMPAIGN_ACCOUNTS'

      def self.offered_to?(account_id)
        NamedAccounts.include?(ACCOUNTS_VARIABLE, account_id)
      end

      # Campaign: none can be made or changed, and one whose time comes is not
      # sent. It can still be deleted, and one that is being sent is finished.
      module Guard
        extend ActiveSupport::Concern

        PROGRESS = %w[campaign_status started_at completed_at updated_at].freeze

        prepended do
          validate :whatsapp_campaigns_are_offered, if: -> { new_record? || (changed - PROGRESS).any? }
        end

        def trigger!
          super unless closed_whatsapp_campaign?
        end

        private

        def closed_whatsapp_campaign?
          inbox&.inbox_type == 'Whatsapp' && !Campaigns.offered_to?(account_id)
        end

        def whatsapp_campaigns_are_offered
          errors.add(:base, I18n.t('inclamo.whatsapp_cloud.campaigns.closed')) if closed_whatsapp_campaign?
        end
      end

      # DashboardController: whether the account of this page has them
      # (window.globalConfig). A page that is not of an account says no.
      module DashboardConfig
        private

        def set_global_config
          super
          @global_config['INCLAMO_WHATSAPP_CAMPAIGNS'] = Campaigns.offered_to?(NamedAccounts.of_page(request))
        end
      end
    end
  end
end
