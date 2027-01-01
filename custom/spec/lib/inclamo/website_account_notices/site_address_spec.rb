# frozen_string_literal: true

require 'rails_helper'

# How the address of a website inbox is read for the store app: as people write
# it into Chatwoot's field, which takes any text.
RSpec.describe Inclamo::WebsiteAccountNotices::SiteAddress do
  def origins(*texts)
    texts.map { |text| described_class.new(text).origin }.uniq
  end

  it 'is the host with https://, whatever else is written' do
    expect(origins('shop.example', 'https://shop.example', 'HTTPS://Shop.Example/', 'shop.example/catalog', 'shop.example?a=1', 'shop.example#top',
                   "  shop.example\n", 'shop.example.', 'https://shop.example:443/x', 'https://ann:pw@shop.example/x',
                   'https://shop.example/кошик?q=a b')).to eq(['https://shop.example'])
    expect(origins('my-shop.example', 'xn--80aairftm.xn--j1amh', 'shop_1.example', 'www.shop.co.uk'))
      .to eq(['https://my-shop.example', 'https://xn--80aairftm.xn--j1amh', 'https://shop_1.example', 'https://www.shop.co.uk'])
  end

  it 'keeps a port that is not the usual one' do
    expect(origins('shop.example:8443', 'https://shop.example:8443/x')).to eq(['https://shop.example:8443'])
  end

  it 'has a host in another alphabet in the form the network knows' do
    expect(origins('магазин.укр', 'https://Магазин.УКР/кошик', 'https://магазин.укр.')).to eq(['https://xn--80aairftm.xn--j1amh'])
    expect(origins('straße.example')).to eq(['https://xn--strae-oqa.example'])
    expect(origins('магазин.example:8443')).to eq(['https://xn--80aairftm.example:8443'])
  end

  it 'is none without an inbox, for an empty text and for http://, which is nobody\'s mistake to correct' do
    [nil, '', "  \n", 'http://shop.example', 'HTTP://магазин.укр/кошик'].each do |text|
      expect(described_class.new(text)).to have_attributes(origin: nil, unreadable?: false, field: { site_url: nil })
    end
  end

  it 'is none at a host that is nobody\'s own website, this helpdesk\'s among them' do
    with_modified_env(FRONTEND_URL: 'https://helpdesk.example.test') do
      ['https://helpdesk.example.test', 'helpdesk.example.test/app', 'https://www.instagram.com/candles', 'facebook.com', 'prom.ua/c1'].each do |text|
        expect(described_class.new(text)).to have_attributes(origin: nil, unreadable?: false, field: { site_url: nil }), text
      end
      expect(origins('candles.prom.ua')).to eq(['https://candles.prom.ua'])
    end
  end

  it 'does not read when no host of a website is written, and then names none' do
    ['our new shop', 'shop', 'https://', 'https://localhost', 'ftp://shop.example', 'team@shop.example', 'mailto:team@shop.example',
     'https:/shop.example', 'https:shop.example', 'shop .example', 'shop..example', '.example',
     'shop.example:port', "shop.example\u200b", 'shop。example', 'shop℀.example', '[::1]',
     '50%.example', '-', "#{'я' * 250}.укр", "#{'a.' * 126}com"].each do |text|
      expect(described_class.new(text)).to have_attributes(origin: nil, unreadable?: true, field: {}), text
    end
  end

  it 'names the origin in the request where it reads' do
    expect(described_class.new('shop.example/x')).to have_attributes(unreadable?: false, field: { site_url: 'https://shop.example' })
  end
end
