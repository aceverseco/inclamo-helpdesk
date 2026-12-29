# frozen_string_literal: true

require 'rails_helper'

# The two forms of a website's host: the one people write and the one the
# network knows. What each reader makes of a whole address is in
# custom/spec/lib/inclamo/provisioning/website_address_spec.rb and
# custom/spec/lib/inclamo/website_account_notices/site_address_spec.rb.
RSpec.describe Inclamo::SiteHost do
  it 'shows a host, alone or in an address, in the letters people write it with' do
    expect(described_class.shown('https://xn--80aairftm.xn--j1amh')).to eq('https://магазин.укр')
    expect(described_class.shown('shop.xn--80aairftm.example')).to eq('shop.магазин.example')
    ['https://example.com', 'example.com:8443', '', 'xn--', 'https://магазин.укр'].each { |text| expect(described_class.shown(text)).to eq(text) }
  end

  it 'leaves a host as the network has it when it is not in letters or does not lead back to the same name' do
    # Not the code of any letters; the code of plain ones; and that of a sign
    # that reads as a slash.
    ['https://xn--99999999999.example', 'https://xn--example-.com', "https://#{Addressable::IDNA.to_ascii('a⁄b')}.example"].each do |text|
      expect(described_class.shown(text)).to eq(text)
    end
  end

  it 'has no network name for a host a browser reads as another' do
    expect(described_class.network_name('Магазин.укр.')).to eq('xn--80aairftm.xn--j1amh')
    ["магазин\u200b.укр", 'магазин。укр'].each { |host| expect(described_class.network_name(host)).to be_nil, host.inspect }
  end
end
