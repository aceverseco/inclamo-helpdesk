# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::WhatsappCloud::GraphAddress do
  # Classes of their own: the real ones serve every other spec.
  let(:services) { described_class::FIXED_IN.map { |name| Class.new.tap { |made| made.const_set(:BASE_URI, name.constantize::BASE_URI) } } }

  def addresses(base_url:, e2e:)
    with_modified_env(WHATSAPP_CLOUD_BASE_URL: base_url, INCLAMO_E2E: e2e) { described_class.install(services) }
    services.map { |service| service::BASE_URI }.uniq
  end

  it "asks Meta itself outside the end-to-end environment, and there without a stand-in's address" do
    expect(addresses(base_url: 'http://stand-in.test', e2e: nil)).to eq(['https://graph.facebook.com'])
    expect(addresses(base_url: nil, e2e: '1')).to eq(['https://graph.facebook.com'])
  end

  it 'asks the stand-in in the end-to-end environment, after a reload too' do
    2.times { expect(addresses(base_url: 'http://stand-in.test', e2e: '1')).to eq(['http://stand-in.test']) }
  end

  it "names every WhatsApp service with Meta's address in its code" do
    fixed = Rails.root.glob('app/services/whatsapp/**/*.rb').select { |file| file.read.match?(%r{= 'https://graph\.facebook\.com'}) }

    expect(fixed.map { |file| "Whatsapp::#{file.basename('.rb').to_s.camelize}" }).to match_array(described_class::FIXED_IN)
  end
end
