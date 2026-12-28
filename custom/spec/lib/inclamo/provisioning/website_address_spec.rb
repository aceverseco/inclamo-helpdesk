# frozen_string_literal: true

require 'rails_helper'

# The website a person types for their account.
RSpec.describe Inclamo::Provisioning::WebsiteAddress do
  it 'reads a site however it is typed, as https and its host' do
    ['example.com', ' Example.com ', 'example.com.', 'http://example.com', 'https://example.com/shop?sort=new#top', 'HTTPS://EXAMPLE.COM:8443/',
     'example.com/shop'].each { |text| expect(described_class.read(text)).to eq('https://example.com'), text }
    expect(described_class.read('www.example.co.uk')).to eq('https://www.example.co.uk')
    expect(described_class.read('xn--80aaa.xn--j1amh')).to eq('https://xn--80aaa.xn--j1amh')
  end

  it 'reads nothing from a text that names no site' do
    [nil, '', ' ', 'example', 'localhost', 'localhost:3000', '127.0.0.1', 'https://', 'exa mple.com', '-a.com', 'a_b.com', 'person@example.com',
     'https://name:password@example.com', 'ftp://example.com', 'mailto:person@example.com', 'javascript:alert(1)', "#{'a.' * 127}com",
     "example.com/#{'a' * 2048}"].each { |text| expect(described_class.read(text)).to be_nil, text.inspect }
  end
end
