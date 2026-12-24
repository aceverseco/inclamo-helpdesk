# frozen_string_literal: true

require 'rails_helper'

# One request to TikTok Shop: its address may carry the app secret or a
# refresh token and its body a buyer's message, so nothing instrumenting
# Net::HTTP (Sentry's spans record the query and the body) sees it.
RSpec.describe Inclamo::TiktokShop::Http do
  let(:address) { URI('https://auth.tiktok-shops.com/api/v2/token/refresh?app_key=app-key-for-specs&app_secret=app-secret-for-specs') }

  it 'sends past instrumentation prepended to Net::HTTP' do
    seen = []
    recorder = Module.new do
      define_method(:request) do |request, body = nil, &block|
        seen << request.path
        super(request, body, &block)
      end
    end
    allow(Net::HTTP).to receive(:new).and_wrap_original do |original, *arguments|
      original.call(*arguments).tap { |http| http.singleton_class.prepend(recorder) }
    end
    stub = stub_request(:get, address.to_s).to_return(status: 200, body: '{"code":0}')

    response = described_class.request(:get, address)

    expect(response.code).to eq('200')
    expect(stub).to have_been_requested.once
    expect(seen).to be_empty
  end

  it 'turns a timeout into its own error' do
    stub_request(:get, address.to_s).to_timeout

    expect { described_class.request(:get, address) }.to raise_error(Inclamo::TiktokShop::Error::Timeout)
  end
end
