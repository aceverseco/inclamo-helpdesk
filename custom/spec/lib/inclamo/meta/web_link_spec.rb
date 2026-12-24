# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::Meta::WebLink do
  def normalize(text)
    described_class.normalize(text)
  end

  it 'keeps an absolute web address' do
    expect(normalize('https://shop.example.com/boots?size=42&colour=red#top')).to eq('https://shop.example.com/boots?size=42&colour=red#top')
    expect(normalize('http://shop.example.com:8080/')).to eq('http://shop.example.com:8080/')
    expect(normalize('HTTPS://Shop.Example.com')).to eq('https://shop.example.com/')
  end

  it 'stores a host and a path in another alphabet in the form browsers send' do
    expect(normalize('https://магазин.укр/чоботи?колір=чорний'))
      .to eq('https://xn--80aairftm.xn--j1amh/%D1%87%D0%BE%D0%B1%D0%BE%D1%82%D0%B8?%D0%BA%D0%BE%D0%BB%D1%96%D1%80=%D1%87%D0%BE%D1%80%D0%BD%D0%B8%D0%B9')
  end

  it 'keeps what it stored as it is' do
    stored = normalize('https://магазин.укр/чоботи/100%')

    expect(normalize(stored)).to eq(stored)
  end

  it 'refuses anything else' do
    ['', 'shop.example.com', '/boots', '//shop.example.com/boots', 'ftp://shop.example.com', 'javascript:alert(1)', 'mailto:maya@example.com',
     'data:text/html,hi', 'https://', 'https:///boots', 'https:boots', 'https://exa mple.com', "https://example.com/\nboots", "https://example.com/\u0000",
     " https://example.com\t", 'https://exa[mple.com', 'https://[::1', nil, 5, { 'a' => 'b' }].each do |text|
      expect(normalize(text)).to be_nil, "took #{text.inspect}"
    end
  end

  it 'refuses an address with a user name or a password' do
    %w[https://maya@example.com https://maya:secret@example.com https://:@example.com https://example.com\\@elsewhere.example.com].each do |text|
      expect(normalize(text)).to be_nil, "took #{text}"
    end
  end

  it 'refuses a host with a character that browsers drop or take for a dot, plain or escaped' do
    ["\u200B", "\u00AD", "\u2060", "\u200E", "\uFE0F", "\u034F", "\u3002", "\uFF61"].each do |character|
      ["https://example.com#{character}", "https://exa#{character}mple.com/", "https://exa#{CGI.escape(character)}mple.com/"].each do |text|
        expect(normalize(text)).to be_nil, "took #{text.inspect}"
      end
    end
    # In a path it is encoded, as a browser does it.
    expect(normalize("https://example.com/a\u200Bb")).to eq('https://example.com/a%E2%80%8Bb')
  end

  it 'refuses a host or a port no browser would open' do
    %w[https://%FF.example.com/ https://example.com%40evil.example.com/ https://example.com%2Fevil.example.com/ https://example.com%23.example.com/
       https://example.com%00/ https://exa%20mple.com/ https://℀.example.com/ https://example.com:99999/].each do |text|
      expect(normalize(text)).to be_nil, "took #{text}"
    end
  end

  it 'takes the hosts that browsers do' do
    { 'https://пример.рф/' => 'https://xn--e1afmkfd.xn--p1ai/', 'https://日本語.jp/' => 'https://xn--wgv71a119e.jp/',
      'https://xn--e1afmkfd.xn--p1ai/' => 'https://xn--e1afmkfd.xn--p1ai/', 'https://[::1]:8443/' => 'https://[::1]:8443/',
      'https://192.0.2.1/' => 'https://192.0.2.1/', 'https://my_shop.example.com/' => 'https://my_shop.example.com/' }.each do |text, stored|
      expect(normalize(text)).to eq(stored)
    end
  end

  it 'gives the forms people write a stored address in: as stored, as the card shows it, as it was pasted' do
    stored = normalize('https://магазин.укр/чоботи?колір=чорний')

    expect(described_class.forms(stored)).to eq([stored, 'https://xn--80aairftm.xn--j1amh/чоботи?колір=чорний', 'https://магазин.укр/чоботи?колір=чорний'])
  end

  it 'gives a readable form also of an address that does not decode' do
    expect(described_class.forms('https://shop.example.com/%FF')).to include("https://shop.example.com/\uFFFD")
    ['https://xn--99999999999.example.com/', 'https://xn--a-ecp.example.com/', 'https://xn--.example.com/'].each do |address|
      expect(described_class.forms(address)).to include(address).and all(be_valid_encoding.and(start_with('https://')))
    end
  end

  it 'limits the length of what is stored' do
    path = 'a' * (2048 - 'https://example.com/'.length)

    expect(normalize("https://example.com/#{path}")).to be_present
    expect(normalize("https://example.com/#{path}a")).to be_nil
    # Each letter takes six characters once it is encoded.
    expect(normalize("https://example.com/#{'ч' * 400}")).to be_nil
  end
end
