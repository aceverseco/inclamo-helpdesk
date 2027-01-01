# frozen_string_literal: true

require 'rails_helper'

# The hosts that are nobody's own website (capability
# website-account-agent-connection).
RSpec.describe Inclamo::SharedHost do
  def shared(*addresses)
    addresses.select { |address| described_class.at?(address) }
  end

  around { |example| with_modified_env(FRONTEND_URL: 'https://Helpdesk.example.test:8443/') { example.run } }

  it 'has the services where many people have a page each, under any of their names' do
    hosts = %w[instagram.com www.instagram.com Instagram.com. facebook.com m.facebook.com uk-ua.facebook.com fb.com tiktok.com www.tiktok.com t.me
               youtube.com linktr.ee taplink.cc sites.google.com maps.app.goo.gl www.etsy.com]
    pages = ['https://www.instagram.com/candles.lviv/', 'http://facebook.com/candles?ref=1', " t.me/candles\n", 'HTTPS://Instagram.com:443/x']

    expect(shared(*hosts, *pages)).to eq([*hosts, *pages])
  end

  it 'has a marketplace, and not the site a seller has under its name' do
    expect(shared('prom.ua', 'www.prom.ua', 'm.olx.ua', 'rozetka.com.ua')).to eq(['prom.ua', 'www.prom.ua', 'm.olx.ua', 'rozetka.com.ua'])
    expect(shared('candles.prom.ua', 'candles.olx.ua')).to be_empty
  end

  it 'has this helpdesk, and not its neighbours' do
    expect(shared('helpdesk.example.test', 'HELPDESK.example.test')).to eq(['helpdesk.example.test', 'HELPDESK.example.test'])
    expect(shared('example.test', 'shop.helpdesk.example.test')).to be_empty
  end

  it 'has no other website, one whose name only looks like a service among them' do
    expect(shared('example.com', 'myfacebook.com', 'facebook.com.example', 'fox.com', 'instagram.com.ua',
                  'https://example.com/instagram.com', 'me@instagram.com', 'our shop', '', nil)).to be_empty
  end

  it 'has nobody when the installation has no address of its own' do
    [nil, '', 'not an address'].each do |address|
      with_modified_env(FRONTEND_URL: address) { expect(shared('example.com', '', nil)).to be_empty }
    end
  end
end
