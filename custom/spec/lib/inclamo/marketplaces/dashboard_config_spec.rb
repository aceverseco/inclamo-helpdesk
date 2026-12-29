# frozen_string_literal: true

require 'rails_helper'

# The page itself needs the built interface; what it hands to the interface
# (window.globalConfig) is read here.
RSpec.describe Inclamo::Marketplaces::DashboardConfig do
  def global_config(offered)
    with_modified_env(INCLAMO_MARKETPLACES: offered) do
      controller = DashboardController.new
      controller.send(:set_global_config)
      controller.instance_variable_get(:@global_config)
    end
  end

  def shown?(offered)
    global_config(offered)['INCLAMO_MARKETPLACES']
  end

  it 'offers the page where the operator offers a platform' do
    expect(shown?('prom')).to be(true)
    expect([nil, '', ' , ', 'no-such-market'].map { |offered| shown?(offered) }).to all(be(false))
  end

  it 'keeps the page while a shop is connected on the installation, one with a refused key too' do
    connection = create(:inclamo_marketplace_connection)
    expect(shown?('')).to be(true)
    connection.update!(status: 'refused')
    expect(shown?('')).to be(true)

    connection.disconnect!
    expect(shown?('')).to be(false)
  end

  it 'says whether public questions and reviews are read here' do
    said = [nil, 'prom', 'rozetka'].map do |platforms|
      with_modified_env(INCLAMO_MARKETPLACE_PUBLIC: platforms) { global_config('rozetka')['INCLAMO_MARKETPLACE_PUBLIC'] }
    end

    expect(said).to eq([false, false, true])
  end

  it "keeps the rest of the installation's settings, and says nothing of the shops" do
    create(:inclamo_marketplace_connection, name: 'Example Shop')

    expect(global_config('prom')).to include('INSTALLATION_NAME', 'INCLAMO_TIKTOK_SHOP')
    expect(global_config('prom').to_json).not_to include('Example Shop')
  end
end
