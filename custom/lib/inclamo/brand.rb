# frozen_string_literal: true

module Inclamo
  # The product's name and the operator's address where Chatwoot would show its
  # own. Both modules are prepended in custom/config/overlay.rb; no file of
  # Chatwoot is changed.
  module Brand
    NAME = 'Inclamo'
    CHATWOOT_NAME = 'Chatwoot'

    module_function

    # An installation that still carries Chatwoot's default name (set up before
    # the overlay) goes by the product's.
    def name_shown(installation_name)
      installation_name == CHATWOOT_NAME ? NAME : installation_name
    end

    # What a new installation starts with in place of Chatwoot's defaults. The
    # mark under the chat ("Powered by") leads to the helpdesk's own address, the
    # only one of the operator's known here, and the operator may name another in
    # the super admin console, which lists what is not locked. Without an address
    # people can open, Chatwoot's default stays.
    def first_settings
      address = Provisioning.helpdesk_url
      { 'INSTALLATION_NAME' => { 'value' => NAME } }.tap do |settings|
        settings['WIDGET_BRAND_URL'] = { 'value' => address, 'locked' => false } if address.match?(%r{\Ahttps?://[^/]})
      end
    end

    # ConfigLoader: writes the settings an installation does not have yet and
    # leaves those it has. The rest of config/installation_config.yml is read as
    # Chatwoot wrote it.
    module InstallationDefaults
      def general_configs
        ours = Brand.first_settings
        @inclamo_general_configs ||= super.map { |config| config.merge(ours.fetch(config['name'], {})) }.freeze
      end
    end

    # DashboardController: the name people see.
    module DashboardName
      private

      def set_global_config
        super
        @global_config['INSTALLATION_NAME'] = Brand.name_shown(@global_config['INSTALLATION_NAME'])
      end
    end
  end
end
