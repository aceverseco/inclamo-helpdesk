# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_stubs')

RSpec.describe Inclamo::Meta::Client do
  let(:path) { "#{MetaStubs::PAGE_ID}/published_posts" }
  let(:client) { described_class.new(app_secret: nil) }

  def read(after: nil)
    client.page(path, fields: 'id,message', token: MetaStubs::PAGE_TOKEN, after: after)
  end

  def failure
    read
  rescue Inclamo::Meta::Error => e
    e
  end

  it 'asks for a page with the token in a header and nowhere else' do
    stub_meta(path, meta_fixture('page_posts_second'), after: 'POSTS2')

    page = read(after: 'POSTS2')

    expect(page.items.pluck('id')).to eq(%w[100000000000001_1005 100000000000001_1006])
    expect(a_request(:get, "#{MetaStubs::GRAPH}/#{path}").with(
             query: { 'fields' => 'id,message', 'limit' => '50', 'after' => 'POSTS2' },
             headers: { 'Authorization' => "Bearer #{MetaStubs::PAGE_TOKEN}" }
           )).to have_been_made.once
  end

  it "proves that it holds the app's secret, when there is one" do
    stub_meta(path)

    described_class.new(app_secret: 'app-secret-for-specs').page(path, fields: 'id', token: MetaStubs::PAGE_TOKEN)

    proof = OpenSSL::HMAC.hexdigest('SHA256', 'app-secret-for-specs', MetaStubs::PAGE_TOKEN)
    expect(meta_calls.with { |request| request.uri.query_values['appsecret_proof'] == proof }).to have_been_made.once
  end

  it 'has a next page only while Meta names one, however few items this one has' do
    stub_meta(path, { data: [], paging: meta_paging('NEXT') })
    expect(read).to have_attributes(items: [], after: 'NEXT')

    stub_meta(path, meta_fixture('page_posts_second'))
    expect(read.after).to be_nil

    stub_meta(path, { data: [] })
    expect(read.after).to be_nil
  end

  {
    'reconnect' => [[190, 463], [102, nil]],
    'permission' => [[10, nil], [3, nil], [200, nil], [283, nil], [100, 33]],
    'rate_limited' => [[4, nil], [17, nil], [32, nil], [341, nil], [613, nil], [80_001, nil], [80_002, nil], [80_006, nil]],
    'unavailable' => [[1, nil], [2, nil], [100, nil], [368, nil]]
  }.each do |status, codes|
    it "answers #{status} to Meta's #{codes.map { |code| code.compact.join('/') }.join(', ')}, without Meta's words" do
      codes.each do |code, subcode|
        stub_meta_error(path, code, subcode: subcode)

        expect(failure).to have_attributes(status: status, code: code, subcode: subcode)
        expect(failure.message).not_to include(MetaStubs::PAGE_TOKEN)
      end
    end
  end

  # The two answers are Meta's own, of 23 December 2026.
  it 'tells a permission that is missing from a cursor that is not valid, which have one code' do
    refused = lambda do |words|
      stub_meta(path, { error: { message: "(#100) #{words}", type: 'OAuthException', code: 100, fbtrace_id: 'TRACE' } }, status: 400)
      failure
    end

    expect(refused.call('Object does not exist, cannot be loaded due to missing permission or reviewable feature, or does not support this ' \
                        "operation. This endpoint requires the 'pages_read_engagement' permission or the 'Page Public Content Access' feature."))
      .to have_attributes(status: 'permission', transient?: false)
    expect(refused.call('Invalid cursor: QVFIUnonsens')).to have_attributes(status: 'unavailable', transient?: false)
  end

  it 'takes a server error, a broken answer and one of another shape as unavailable' do
    [[500, 'oops'], [200, '{"data": ['], [200, '[]'], [200, '{"data": "none"}'], [200, ''], [400, 'null']].each do |status, body|
      stub_meta(path, body, status: status)

      expect(failure).to have_attributes(status: 'unavailable')
    end
    stub_meta(path, 'slow down', status: 429)
    expect(failure).to have_attributes(status: 'rate_limited')
  end

  it 'takes a timeout, a lost connection and an endless answer as unavailable' do
    address = %r{\A#{Regexp.escape(MetaStubs::GRAPH)}/}
    stub_request(:get, address).to_timeout
    expect(failure).to have_attributes(status: 'unavailable')

    stub_request(:get, address).to_raise(Errno::ECONNRESET)
    expect(failure).to have_attributes(status: 'unavailable')

    stub_const('Inclamo::Meta::Http::MAX_ANSWER', 100)
    stub_meta(path, meta_fixture('page_posts'))
    expect(failure).to have_attributes(status: 'unavailable')
  end

  it 'does not follow a redirect, which would carry the token elsewhere' do
    elsewhere = stub_request(:get, 'https://elsewhere.example.com/')
    stub_request(:get, %r{\A#{Regexp.escape(MetaStubs::GRAPH)}/}).to_return(status: 302, headers: { 'Location' => 'https://elsewhere.example.com/' })

    expect(failure).to have_attributes(status: 'unavailable')
    expect(elsewhere).not_to have_been_requested
  end

  it 'makes one call for one page, also when the call fails' do
    http = nil
    allow(Net::HTTP).to receive(:new).and_wrap_original { |original, *arguments| http = original.call(*arguments) }
    stub_meta(path)

    read

    expect(http.max_retries).to eq(0)
  end
end
