# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::Brand do
  let(:name_of) { ->(configs) { configs.find { |config| config['name'] == 'INSTALLATION_NAME' }['value'] } }
  let(:chatwoot_defaults) { YAML.safe_load(Rails.root.join('config/installation_config.yml').read) }

  around { |example| with_modified_env(FRONTEND_URL: 'https://helpdesk.example.test') { example.run } }

  it 'names a new installation after the product' do
    expect(name_of.call(chatwoot_defaults)).to eq('Chatwoot')
    expect(name_of.call(ConfigLoader.new.general_configs)).to eq('Inclamo')
  end

  it "leaves every other default of Chatwoot's installation config as it is" do
    changed = %w[INSTALLATION_NAME WIDGET_BRAND_URL]
    others = ->(configs) { configs.reject { |config| changed.include?(config['name']) } }

    expect(others.call(ConfigLoader.new.general_configs)).to eq(others.call(chatwoot_defaults))
  end

  # "Powered by", under the chat.
  describe 'the address of the mark' do
    def mark
      InstallationConfig.find_by(name: 'WIDGET_BRAND_URL')
    end

    before do
      InstallationConfig.where(name: 'WIDGET_BRAND_URL').delete_all
      GlobalConfig.clear_cache
    end

    after { GlobalConfig.clear_cache }

    it "is the helpdesk's own in a new installation, which the operator may change in the console" do
      with_modified_env(FRONTEND_URL: 'https://helpdesk.example.test/') { ConfigLoader.new.process }

      expect(mark).to have_attributes(value: 'https://helpdesk.example.test', locked: false)
      expect(InstallationConfig.editable).to include(mark)
    end

    it 'stays what it is in an installation that has one, whoever set it' do
      ['https://example.com', 'https://www.chatwoot.com'].each do |address|
        InstallationConfig.find_or_initialize_by(name: 'WIDGET_BRAND_URL').update!(value: address, locked: true)
        ConfigLoader.new.process

        expect(mark).to have_attributes(value: address, locked: true)
      end
    end

    it "is Chatwoot's default where the helpdesk has no address people can open" do
      chatwoots = chatwoot_defaults.find { |config| config['name'] == 'WIDGET_BRAND_URL' }

      [nil, '', 'helpdesk.example.test'].each do |address|
        with_modified_env(FRONTEND_URL: address) { expect(ConfigLoader.new.general_configs).to include(chatwoots) }
      end
    end
  end

  # The page itself needs the built interface; the name it is given is read here.
  describe 'the dashboard' do
    def name_shown_when_installation_is(value)
      config = InstallationConfig.find_or_initialize_by(name: 'INSTALLATION_NAME')
      config.value = value
      config.save!
      GlobalConfig.clear_cache
      controller = DashboardController.new
      controller.send(:set_global_config)
      controller.instance_variable_get(:@global_config)['INSTALLATION_NAME']
    end

    it "shows the product's name while the installation carries Chatwoot's default" do
      expect(name_shown_when_installation_is('Chatwoot')).to eq('Inclamo')
    end

    it 'shows a name the owner chose' do
      expect(name_shown_when_installation_is('Acme Support')).to eq('Acme Support')
    end
  end
end
